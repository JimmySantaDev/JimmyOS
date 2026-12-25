/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Reject false stick jumps before anything else sees them.
 *
 * Copyright (c) 2026 JimmyOS contributors
 *
 * Some left sticks report a sudden jump to the far bottom right (both
 * axes high at once) in frames that are otherwise valid. The stick
 * moves inside a round opening, so it cannot be near the end of both
 * axes at the same time. Two rules, one UART frame is about 15 ms:
 *
 *   corner  Both axes past MF_GL_CORNER_PCT of their positive travel,
 *           reached by a jump. Never passed on. The last good position
 *           is held for MF_GL_HOLD frames, then the stick reads as
 *           centered until it leaves the corner. A stick that is moved
 *           there in ordinary steps is passed on.
 *   jump    Any other step over MF_GL_JUMP counts waits for one more
 *           frame. It passes if the stick is still away from the old
 *           position. A real flick is late by that one frame.
 *
 * On the way back from a corner, a big step also has to stop moving
 * before it passes, for at most MF_GL_SETTLE frames.
 *
 * No kernel calls: glitch_test.c builds this file on the host.
 */
#ifndef MF_GLITCH_H
#define MF_GLITCH_H

#define MF_GL_CORNER_PCT	85
#define MF_GL_JUMP		40
#define MF_GL_HOLD		4
#define MF_GL_SETTLE		4
#define MF_GL_SAME		12

struct mf_glitch {
	int good_x, good_y;	/* last position passed on */
	int pend_x, pend_y;	/* big step waiting for one more frame */
	bool started;
	bool pending;
	unsigned int bad_run;	/* corner frames in a row */
	unsigned int settle;	/* strict frames left after a corner */
	unsigned int corners;	/* corner events */
	unsigned int longest;	/* longest corner event, in frames */
	unsigned int singles;	/* other one-frame jumps dropped */
	int worst_x, worst_y;	/* raw values of the last corner event */
};

static inline int mf_gl_step(int x0, int y0, int x1, int y1)
{
	int dx = x1 > x0 ? x1 - x0 : x0 - x1;
	int dy = y1 > y0 ? y1 - y0 : y0 - y1;

	return dx > dy ? dx : dy;
}

static inline bool mf_gl_high(int raw, int zero, int max)
{
	return (raw - zero) * 100 >= (max - zero) * MF_GL_CORNER_PCT;
}

/*
 * One raw sample of one stick. Replaces *x and *y with the position to
 * use. Centers and maxima are the active calibration.
 */
static inline void mf_glitch_filter(struct mf_glitch *g, int *x, int *y,
				    int zero_x, int max_x,
				    int zero_y, int max_y)
{
	int rx = *x, ry = *y;
	bool big, pass;

	if (!g->started) {
		g->started = true;
		g->good_x = zero_x;
		g->good_y = zero_y;
	}

	big = mf_gl_step(g->good_x, g->good_y, rx, ry) > MF_GL_JUMP;

	if (mf_gl_high(rx, zero_x, max_x) && mf_gl_high(ry, zero_y, max_y) &&
	    (big || g->bad_run)) {
		if (!g->bad_run)
			g->corners++;
		g->bad_run++;
		if (g->bad_run > g->longest)
			g->longest = g->bad_run;
		g->worst_x = rx;
		g->worst_y = ry;
		g->pending = false;
		g->settle = MF_GL_SETTLE;
		if (g->bad_run > MF_GL_HOLD) {
			g->good_x = zero_x;
			g->good_y = zero_y;
		}
		*x = g->good_x;
		*y = g->good_y;
		return;
	}
	g->bad_run = 0;

	if (!big) {
		if (g->pending)
			g->singles++;
		pass = true;
	} else if (!g->pending) {
		pass = false;
	} else if (g->settle) {
		pass = mf_gl_step(g->pend_x, g->pend_y, rx, ry) <= MF_GL_SAME;
	} else {
		pass = true;
	}

	if (g->settle)
		g->settle--;

	if (!pass) {
		g->pending = true;
		g->pend_x = rx;
		g->pend_y = ry;
		*x = g->good_x;
		*y = g->good_y;
		return;
	}
	g->pending = false;
	g->good_x = rx;
	g->good_y = ry;
}

#endif
