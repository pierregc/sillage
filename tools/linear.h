#ifndef SILLAGE_LINEAR_H
#define SILLAGE_LINEAR_H

#include <algorithm>
#include <cmath>
#include <utility>

struct Vec {
    double x = 0, y = 0, z = 0;
};
inline Vec operator+(Vec a, Vec b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec operator-(Vec a, Vec b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec operator*(double s, Vec a) { return {s * a.x, s * a.y, s * a.z}; }
inline double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
inline Vec cross(Vec a, Vec b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
inline double length(Vec a) { return std::sqrt(dot(a, a)); }

struct Mat {
    Vec row[3];
};
inline Mat identity() { return {{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}}; }
inline Mat operator+(const Mat &a, const Mat &b) {
    return {{a.row[0] + b.row[0], a.row[1] + b.row[1], a.row[2] + b.row[2]}};
}
inline Mat operator*(double s, const Mat &a) { return {{s * a.row[0], s * a.row[1], s * a.row[2]}}; }
inline Vec operator*(const Mat &a, Vec v) { return {dot(a.row[0], v), dot(a.row[1], v), dot(a.row[2], v)}; }
inline Mat operator*(const Mat &a, const Mat &b) {
    Mat c;
    for (int i = 0; i < 3; ++i) {
        c.row[i] = a.row[i].x * b.row[0] + a.row[i].y * b.row[1] + a.row[i].z * b.row[2];
    }
    return c;
}
inline Mat transposed(const Mat &a) {
    return {{{a.row[0].x, a.row[1].x, a.row[2].x}, {a.row[0].y, a.row[1].y, a.row[2].y},
             {a.row[0].z, a.row[1].z, a.row[2].z}}};
}
inline double determinant(const Mat &a) { return dot(a.row[0], cross(a.row[1], a.row[2])); }
inline Mat inverse(const Mat &a) {
    Mat c = {{cross(a.row[1], a.row[2]), cross(a.row[2], a.row[0]), cross(a.row[0], a.row[1])}};
    return 1.0 / dot(a.row[0], c.row[0]) * transposed(c);
}

// Turns the rows of `a` until they are at right angles (one-sided Jacobi): on return a's rows are the singular
// values times one side's vectors, longest first, and `turned` holds the other side's.
inline void singular(Mat &a, Mat &turned) {
    turned = identity();
    for (int sweep = 0; sweep < 30; ++sweep) {
        bool still = true;
        for (auto [p, q] : {std::pair{0, 1}, {0, 2}, {1, 2}}) {
            double pp = dot(a.row[p], a.row[p]), qq = dot(a.row[q], a.row[q]), pq = dot(a.row[p], a.row[q]);
            if (std::fabs(pq) <= 1e-15 * std::sqrt(pp * qq)) { continue; }
            still = false;
            double tau = (qq - pp) / (2 * pq);
            double t = std::copysign(1.0, tau) / (std::fabs(tau) + std::sqrt(1 + tau * tau));
            double c = 1 / std::sqrt(1 + t * t), s = t * c;
            for (Mat *m : {&a, &turned}) {
                Vec u = m->row[p], v = m->row[q];
                m->row[p] = c * u - s * v;
                m->row[q] = s * u + c * v;
            }
        }
        if (still) { break; }
    }
    for (auto [p, q] : {std::pair{0, 1}, {1, 2}, {0, 1}}) {
        if (dot(a.row[p], a.row[p]) < dot(a.row[q], a.row[q])) {
            std::swap(a.row[p], a.row[q]);
            std::swap(turned.row[p], turned.row[q]);
        }
    }
}

#endif
