// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0
import { describe, expect, it } from 'vitest';
import { FAR_LEFT, FAR_RIGHT, HALFWAY, NEAR_LEFT, NEAR_RIGHT, outline, type Deg } from '../src/lib/pitchOutline';

// A camera 3 m up, `back` m behind the middle of the near touchline of a 100 x 60 m pitch,
// turned 4 degrees and tipped a little: where it sees a point on the ground, and back again.
const H = 3;
const TURN = (4 * Math.PI) / 180;
const TIP = (2 * Math.PI) / 180;
function see(x: number, z: number, back: number) {
	// World: x along the touchline, z away from the camera, y down. Then the camera's turn and tip.
	const v = [x, H, z + back];
	const a = [v[0] * Math.cos(TURN) - v[2] * Math.sin(TURN), v[1], v[0] * Math.sin(TURN) + v[2] * Math.cos(TURN)];
	const b = [a[0], a[1] * Math.cos(TIP) - a[2] * Math.sin(TIP), a[1] * Math.sin(TIP) + a[2] * Math.cos(TIP)];
	const n = Math.hypot(...b);
	return { yaw: (Math.atan2(b[0], b[2]) * 180) / Math.PI, pitch: (Math.asin(b[1] / n) * 180) / Math.PI };
}
function ground([yaw, pitch]: Deg, back: number): [number, number] {
	const y = (yaw * Math.PI) / 180;
	const t = (pitch * Math.PI) / 180;
	const b = [Math.sin(y) * Math.cos(t), Math.sin(t), Math.cos(y) * Math.cos(t)];
	const a = [b[0], b[1] * Math.cos(TIP) + b[2] * Math.sin(TIP), -b[1] * Math.sin(TIP) + b[2] * Math.cos(TIP)];
	const v = [a[0] * Math.cos(TURN) + a[2] * Math.sin(TURN), a[1], -a[0] * Math.sin(TURN) + a[2] * Math.cos(TURN)];
	const k = H / v[1];
	return [v[0] * k, v[2] * k - back];
}
const marked = (back: number, halfwayAt = 4) => ({
	[NEAR_LEFT]: see(-50, 0, back),
	[NEAR_RIGHT]: see(50, 0, back),
	[FAR_LEFT]: see(-50, 60, back),
	[FAR_RIGHT]: see(50, 60, back),
	[HALFWAY]: see(0, halfwayAt, back)
});

describe('the outline the marked points give', () => {
	it('runs along the goal lines, the far touchline and the halfway line of the pitch they were marked on', () => {
		const lines = outline(marked(3)).map((l) => l.map((p) => ground(p, 3)));
		// The near flags are 173 degrees apart from 3 m behind the touchline: that side is left out.
		expect(lines).toHaveLength(4);
		const [left, far, right, half] = lines;
		for (const [x, z] of left) expect([x, z >= -1e-6 && z <= 60 + 1e-6]).toEqual([expect.closeTo(-50, 6), true]);
		for (const [x] of right) expect(x).toBeCloseTo(50, 6);
		for (const [, z] of far) expect(z).toBeCloseTo(60, 6);
		for (const [x] of half) expect(x).toBeCloseTo(0, 6);
		expect(half[0][1]).toBeCloseTo(4, 6);
		expect(half.at(-1)![1]).toBeCloseTo(60, 6);
	});

	it('draws the near touchline too when its flags are not nearly opposite each other', () => {
		const lines = outline(marked(40)).map((l) => l.map((p) => ground(p, 40)));
		expect(lines).toHaveLength(5);
		for (const [, z] of lines[3]) expect(z).toBeCloseTo(0, 6);
	});

	it('follows a corner that is moved, and the halfway line turns with the goal lines', () => {
		const pts = marked(3);
		pts[FAR_LEFT] = see(-55, 60, 3); // the left goal line now leans out
		const [left, , , half] = outline(pts).map((l) => l.map((p) => ground(p, 3)));
		expect(left.at(-1)![0]).toBeCloseTo(-55, 6);
		// Through its marked point, and no longer square to the touchline: it leans the way the goal line does.
		expect(half[0]).toEqual([expect.closeTo(0, 6), expect.closeTo(4, 6)]);
		expect(half.at(-1)![0]).toBeLessThan(-1);
		expect(half.at(-1)![1]).toBeCloseTo(60, 6);
	});

	it('leaves out the lines of a point that is not marked', () => {
		const { [FAR_RIGHT]: _, ...pts } = marked(3);
		const lines = outline(pts);
		expect(lines).toHaveLength(1); // the left goal line only: no far touchline, right goal line or halfway line
	});
});
