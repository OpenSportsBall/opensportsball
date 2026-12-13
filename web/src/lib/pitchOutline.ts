// SPDX-FileCopyrightText: 2026 The OpenSportsBall Authors
// SPDX-License-Identifier: Apache-2.0

/**
 * The pitch's outline as the five marked points alone give it, in panorama
 * degrees, so the pitch check can draw it while a point is dragged.
 *
 * A straight line on the ground is, seen from the camera, a great circle:
 * two marked points give the whole line with no fit. The halfway line is
 * the one through its marked point that meets the two goal lines where they
 * meet each other (parallel lines on the ground share a vanishing point).
 *
 * The same sums as packages/osb_core/lib/src/pitch_outline.dart and
 * infra/stub-engine/scene.mjs.
 */

/** [yaw, pitch] in degrees: yaw right +, pitch down +. */
export type Deg = [number, number];
type V = [number, number, number];
export interface Marked {
	yaw: number;
	pitch: number;
}

const RAD = Math.PI / 180;
const dir = (p: Marked): V => {
	const y = p.yaw * RAD;
	const t = p.pitch * RAD;
	return [Math.sin(y) * Math.cos(t), Math.sin(t), Math.cos(y) * Math.cos(t)];
};
const deg = (v: V): Deg => [Math.atan2(v[0], v[2]) / RAD, Math.asin(Math.max(-1, Math.min(1, v[1]))) / RAD];
const cross = (a: V, b: V): V => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const dot = (a: V, b: V) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const unit = (a: V): V => {
	const n = Math.hypot(...a) || 1;
	return [a[0] / n, a[1] / n, a[2] / n];
};
const angle = (a: V, b: V) => Math.acos(Math.max(-1, Math.min(1, dot(a, b))));

/** Two corner flags this far apart as the camera sees them (degrees) don't
 *  give their line: they are nearly opposite each other, and a pixel at
 *  either swings the line between them by degrees in front of the camera.
 *  The near touchline's flags usually are. */
export const TOO_FAR_APART = 150;

function arcV(a: V, b: V, steps: number): Deg[] {
	const w = angle(a, b);
	if (w < 1e-9) return [deg(a), deg(b)];
	const out: Deg[] = [];
	for (let i = 0; i <= steps; i++) {
		const f = i / steps;
		const ka = Math.sin((1 - f) * w) / Math.sin(w);
		const kb = Math.sin(f * w) / Math.sin(w);
		out.push(deg([ka * a[0] + kb * b[0], ka * a[1] + kb * b[1], ka * a[2] + kb * b[2]]));
	}
	return out;
}

/** The straight ground line between two marked points, as a polyline. */
export const arc = (a: Marked, b: Marked, steps = 64): Deg[] => arcV(dir(a), dir(b), steps);

/** The halfway line from its marked point to the far touchline, or null
 *  when the corners don't give one (two of them in the same place). */
export function halfwayLine(nl: Marked, fl: Marked, nr: Marked, fr: Marked, h: Marked, steps = 64): Deg[] | null {
	const hv = dir(h);
	const vanish = cross(cross(dir(nl), dir(fl)), cross(dir(nr), dir(fr)));
	const far = cross(cross(hv, vanish), cross(dir(fl), dir(fr)));
	if (Math.hypot(...far) < 1e-9) return null;
	// Of the two opposite directions the lines meet in, the one on the ground.
	const end = unit(far[1] < 0 ? [-far[0], -far[1], -far[2]] : far);
	return arcV(hv, end, steps);
}

export const NEAR_LEFT = 'left corner flag';
export const NEAR_RIGHT = 'right corner flag';
export const FAR_LEFT = 'far left corner flag';
export const FAR_RIGHT = 'far right corner flag';
export const HALFWAY = 'halfway line near the camera';

/** The lines the marked points give: each side whose two corners are
 *  marked (and not too far apart to say), and the halfway line once all
 *  five are. Points left out (not marked, can't be seen) leave their lines out. */
export function outline(points: Record<string, Marked | undefined>): Deg[][] {
	const nl = points[NEAR_LEFT];
	const nr = points[NEAR_RIGHT];
	const fl = points[FAR_LEFT];
	const fr = points[FAR_RIGHT];
	const h = points[HALFWAY];
	const out: Deg[][] = [];
	const sides: [Marked | undefined, Marked | undefined][] = [
		[nl, fl],
		[fl, fr],
		[fr, nr],
		[nl, nr]
	];
	for (const [a, b] of sides) if (a && b && angle(dir(a), dir(b)) / RAD < TOO_FAR_APART) out.push(arc(a, b));
	if (nl && nr && fl && fr && h) {
		const half = halfwayLine(nl, fl, nr, fr, h);
		if (half) out.push(half);
	}
	return out;
}
