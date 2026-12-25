/*
 * Host test for src/mf_glitch.h. Not linked into the image.
 *   gcc -Wall -Wextra -o /tmp/glitch_test glitch_test.c && /tmp/glitch_test
 * Frames are about 15 ms apart. Travel is that of a measured Flip left
 * stick: X 2/103/223, Y 25/139/239.
 */
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "src/mf_glitch.h"

#define ZX 103
#define ZY 139
static int max_x = 223, max_y = 239;
static int fails;

#define CHECK(c, ...) do { if (!(c)) { fails++; printf("FAIL %d: ", __LINE__); \
	printf(__VA_ARGS__); printf("\n"); } } while (0)

static void feed(struct mf_glitch *g, int *x, int *y)
{
	mf_glitch_filter(g, x, y, ZX, max_x, ZY, max_y);
}

/* Position at deflection r (0..1) and angle a, on the measured travel. */
static void pos(double r, double a, int *x, int *y)
{
	double c = r * cos(a), s = r * sin(a);

	*x = (int)lround(ZX + c * (c > 0 ? 223 - ZX : ZX - 2));
	*y = (int)lround(ZY + s * (s > 0 ? 239 - ZY : ZY - 25));
}

/* Circling stick with a snap of len frames to sx,sy. Largest error seen. */
static int snap(double r, double a0, double speed, int len, int sx, int sy,
		int *recover)
{
	struct mf_glitch g = { 0 };
	int worst = 0, i;

	*recover = 0;
	for (i = 0; i < 120 + len; i++) {
		int x, y, tx, ty, e;

		pos(r * (i < 20 ? i / 20.0 : 1), a0 + speed * i, &tx, &ty);
		x = tx;
		y = ty;
		if (i >= 60 && i < 60 + len) {
			x = sx;
			y = sy;
		}
		feed(&g, &x, &y);
		/* Never further out toward the corner than the thumb is,
		 * plus the distance the thumb moves while held. */
		if (x > ZX + (max_x - ZX) * 85 / 100 &&
		    y > ZY + (max_y - ZY) * 85 / 100)
			worst = 255;
		e = mf_gl_step(x, y, tx, ty);
		if (i >= 60 + len && e > 0)
			*recover = i - (60 + len) + 1;
	}
	return worst;
}

int main(void)
{
	int len, d, s, rec, worst_rec = 0, n = 0;

	/* Snaps of 15 ms to 3 s from every direction, resting or moving. */
	for (len = 1; len <= 200; len = len < 10 ? len + 1 : len * 2)
		for (d = 0; d < 36; d++)
			for (s = 0; s < 4; s++) {
				static const int to[][2] = {
					{ 255, 255 }, { 250, 254 }, { 245, 245 }, { 255, 248 } };
				static const double sp[] = { 0, 0.05, 0.1, -0.1 };
				static const double rr[] = { 0, 0.5, 1.0 };
				int k;

				for (k = 0; k < 3; k++) {
					int w = snap(rr[k], d * M_PI / 18, sp[s], len,
						     to[s][0], to[s][1], &rec);
					CHECK(!w, "snap len %d dir %d reached output", len, d);
					if (rec > worst_rec)
						worst_rec = rec;
					n++;
				}
			}
	printf("%d snaps, none passed, back on the thumb within %d frames\n", n, worst_rec);
	CHECK(worst_rec <= 2, "slow recovery: %d frames", worst_rec);

	/* Same, with a calibration that recorded the snap as its maximum. */
	max_x = max_y = 255;
	for (d = 0; d < 36; d++)
		CHECK(!snap(1.0, d * M_PI / 18, 0.1, 5, 255, 255, &rec), "wide cal dir %d", d);
	max_x = 223;
	max_y = 239;

	/* Real flicks: center to edge in 1..6 frames, any direction. */
	{
		int late = 0;

		for (len = 1; len <= 6; len++)
			for (d = 0; d < 72; d++) {
				struct mf_glitch g = { 0 };
				int i, x, y, tx, ty, done = -1;

				for (i = 0; i < 10; i++) {
					x = ZX; y = ZY;
					feed(&g, &x, &y);
				}
				for (i = 1; i <= 20; i++) {
					pos(i < len ? (double)i / len : 1, d * M_PI / 36, &tx, &ty);
					x = tx; y = ty;
					feed(&g, &x, &y);
					if (done < 0 && i >= len && x == tx && y == ty)
						done = i - len;
				}
				CHECK(done >= 0 && done <= 1, "flick len %d dir %d: %d", len, d, done);
				if (done > late)
					late = done;
				CHECK(!g.corners, "flick len %d dir %d taken for a corner", len, d);
			}
		printf("flicks: late by at most %d frame\n", late);
	}

	/* Ordinary circling and slow moves are untouched, with noise. */
	{
		struct mf_glitch g = { 0 };
		int i, changed = 0;

		srand(1);
		for (i = 0; i < 100000; i++) {
			int x, y, tx, ty;

			pos(fabs(sin(i * 0.01)), i * 0.07, &tx, &ty);
			tx += rand() % 3 - 1;
			ty += rand() % 3 - 1;
			x = tx; y = ty;
			feed(&g, &x, &y);
			changed += x != tx || y != ty;
		}
		printf("circling: %d of 100000 frames changed\n", changed);
		CHECK(!changed, "ordinary movement was changed");
	}

	/* A corner reached in ordinary steps is passed on. */
	{
		struct mf_glitch g = { 0 };
		int i, x = 0, y = 0;

		for (i = 0; i <= 10; i++) {
			x = ZX + i * 12;
			y = ZY + i * 10;
			feed(&g, &x, &y);
		}
		CHECK(x == 223 && y == 239, "slow corner blocked");
	}

	/*
	 * Down-right held on purpose. On a round opening the diagonal is
	 * about 71% per axis and arrives at once however fast it is. If the
	 * opening were square, a flick to the full corner is late by 0.3 s
	 * and then holds.
	 */
	for (len = 1; len <= 6; len++) {
		struct mf_glitch g = { 0 };
		int i, x = 0, y = 0, held = 0;

		for (i = 1; i <= 400; i++) {
			pos(i < len ? (double)i / len : 1, M_PI / 4, &x, &y);
			feed(&g, &x, &y);
			held += x > ZX + 60 && y > ZY + 50;
		}
		CHECK(held >= 400 - len - 1, "round hold len %d: %d", len, held);

		memset(&g, 0, sizeof(g));
		for (i = 1, held = 0; i <= 400; i++) {
			x = i < len ? ZX + 120 * i / len : 223;
			y = i < len ? ZY + 100 * i / len : 239;
			feed(&g, &x, &y);
			held += x == 223 && y == 239;
		}
		CHECK(held >= 400 - len - MF_GL_DOUBT - 1, "square hold len %d: %d", len, held);
	}

	/* A doubtful corner (below the rail) is dropped while it is short. */
	for (len = 1; len <= MF_GL_DOUBT; len++)
		CHECK(!snap(0.7, 1.0, 0.05, len, 215, 230, &rec), "doubt len %d", len);

	/* A long snap that fades out through the doubtful range. */
	{
		struct mf_glitch g = { 0 };
		static const int fade[][2] = { { 240, 238 }, { 226, 231 }, { 180, 190 }, { 140, 160 } };
		int i, x, y;

		for (i = 0; i < 104; i++) {
			x = i < 100 ? 255 : fade[i - 100][0];
			y = i < 100 ? 255 : fade[i - 100][1];
			feed(&g, &x, &y);
			CHECK(mf_gl_step(x, y, ZX, ZY) <= MF_GL_JUMP, "fade frame %d: %d,%d", i, x, y);
		}
	}

	/* Snap in progress at power-on. */
	{
		struct mf_glitch g = { 0 };
		int x = 255, y = 255;

		feed(&g, &x, &y);
		CHECK(x == ZX && y == ZY, "first frame");
	}
	printf(fails ? "%d FAILED\n" : "all passed\n", fails);
	return !!fails;
}
