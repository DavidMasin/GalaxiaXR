// Small C API around the AprilTag library so Swift only sees plain types.
#ifndef GALAXIA_APRILTAG_H
#define GALAXIA_APRILTAG_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct galaxia_detector galaxia_detector;

/// One detected tag-36h11 marker.
/// Corners are in pixels and follow the AprilTag order: bottom-left, bottom-right,
/// top-right, top-left (as seen with the tag upright).
/// R (row-major) and t give the tag pose in the OpenCV camera frame
/// (x right, y down, z forward). The tag frame is the AprilTag convention:
/// x right, y down, z pointing into the tag.
typedef struct {
    int id;
    int hamming;
    float decision_margin;
    double corners[8];
    double center[2];
    double R[9];
    double t[3];
    double pose_error;
} galaxia_tag;

galaxia_detector *galaxia_detector_create(float quad_decimate, int threads, int refine_edges, int max_hamming);
void galaxia_detector_set_decimate(galaxia_detector *d, float quad_decimate);
void galaxia_detector_destroy(galaxia_detector *d);

/// Runs detection on an 8-bit grayscale image (it is only read, never written).
/// Returns how many tags were written to `out` (at most `max_out`).
int galaxia_detect(galaxia_detector *d,
                   const uint8_t *gray, int width, int height, int stride,
                   double tag_size, double fx, double fy, double cx, double cy,
                   galaxia_tag *out, int max_out);

/// Writes the 10x10 tag-36h11 image for `id` (1 byte per cell, 0 black, 255 white) into `out`.
/// Returns 0 if the id is out of range. Handy for tests and printable tags.
int galaxia_render_tag(int id, uint8_t out[100]);

#ifdef __cplusplus
}
#endif

#endif
