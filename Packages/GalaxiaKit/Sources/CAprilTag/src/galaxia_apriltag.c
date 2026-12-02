#include "galaxia_apriltag.h"

#include <stdlib.h>
#include <string.h>

#include "apriltag.h"
#include "apriltag_pose.h"
#include "tag36h11.h"
#include "common/matd.h"
#include "common/zarray.h"

struct galaxia_detector {
    apriltag_detector_t *td;
    apriltag_family_t *family;
};

galaxia_detector *galaxia_detector_create(float quad_decimate, int threads, int refine_edges, int max_hamming) {
    galaxia_detector *d = calloc(1, sizeof(galaxia_detector));
    if (!d) return NULL;
    d->family = tag36h11_create();
    d->td = apriltag_detector_create();
    apriltag_detector_add_family_bits(d->td, d->family, max_hamming < 0 ? 0 : max_hamming);
    d->td->quad_decimate = quad_decimate;
    d->td->quad_sigma = 0.0f; // never blur in place: the input buffer is read-only
    d->td->nthreads = threads < 1 ? 1 : threads;
    d->td->refine_edges = refine_edges ? true : false;
    d->td->decode_sharpening = 0.25;
    return d;
}

void galaxia_detector_set_decimate(galaxia_detector *d, float quad_decimate) {
    if (d && quad_decimate >= 1.0f) d->td->quad_decimate = quad_decimate;
}

void galaxia_detector_destroy(galaxia_detector *d) {
    if (!d) return;
    apriltag_detector_destroy(d->td);
    tag36h11_destroy(d->family);
    free(d);
}

int galaxia_detect(galaxia_detector *d,
                   const uint8_t *gray, int width, int height, int stride,
                   double tag_size, double fx, double fy, double cx, double cy,
                   galaxia_tag *out, int max_out) {
    if (!d || !gray || !out || max_out <= 0) return 0;

    image_u8_t im = { .width = width, .height = height, .stride = stride, .buf = (uint8_t *)gray };
    zarray_t *dets = apriltag_detector_detect(d->td, &im);
    if (!dets) return 0;

    int count = 0;
    for (int i = 0; i < zarray_size(dets) && count < max_out; i++) {
        apriltag_detection_t *det;
        zarray_get(dets, i, &det);

        galaxia_tag *o = &out[count];
        memset(o, 0, sizeof(*o));
        o->id = det->id;
        o->hamming = det->hamming;
        o->decision_margin = det->decision_margin;
        for (int k = 0; k < 4; k++) {
            o->corners[2 * k] = det->p[k][0];
            o->corners[2 * k + 1] = det->p[k][1];
        }
        o->center[0] = det->c[0];
        o->center[1] = det->c[1];

        apriltag_detection_info_t info = { .det = det, .tagsize = tag_size, .fx = fx, .fy = fy, .cx = cx, .cy = cy };
        apriltag_pose_t pose = { 0 };
        double err = estimate_tag_pose(&info, &pose);
        if (pose.R && pose.t) {
            for (int r = 0; r < 3; r++) {
                for (int c = 0; c < 3; c++) o->R[3 * r + c] = MATD_EL(pose.R, r, c);
                o->t[r] = MATD_EL(pose.t, r, 0);
            }
            o->pose_error = err;
            count++;
        }
        if (pose.R) matd_destroy(pose.R);
        if (pose.t) matd_destroy(pose.t);
    }
    apriltag_detections_destroy(dets);
    return count;
}

int galaxia_render_tag(int id, uint8_t out[100]) {
    apriltag_family_t *tf = tag36h11_create();
    if (id < 0 || (uint32_t)id >= tf->ncodes) { tag36h11_destroy(tf); return 0; }
    image_u8_t *im = apriltag_to_image(tf, id);
    int ok = 0;
    if (im && im->width == 10 && im->height == 10) {
        for (int y = 0; y < 10; y++)
            for (int x = 0; x < 10; x++) out[y * 10 + x] = im->buf[y * im->stride + x];
        ok = 1;
    }
    if (im) image_u8_destroy(im);
    tag36h11_destroy(tf);
    return ok;
}
