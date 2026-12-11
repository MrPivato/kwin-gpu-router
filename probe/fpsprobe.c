// SPDX-License-Identifier: MIT
//
// fpsprobe - measure real Wayland presentation pacing.
//
// Creates a small window, renders a moving bar into three shared-memory
// buffers, and asks the compositor for wp_presentation feedback on every
// commit. The feedback timestamps are the actual vblank times at which the
// frame reached the display, so the reported intervals, missed-vblank counts
// and commit->photon latency are end-to-end measurements, not estimates.
//
// Build with probe/Makefile. Usage:
//   fpsprobe [width] [height] [frames] [fullscreen]
// Defaults: 1600 900 600 0. Writes last.csv in the current directory.

#define _GNU_SOURCE
#include <wayland-client.h>
#include "xdg-shell-client-protocol.h"
#include "presentation-time-client-protocol.h"
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static struct wl_display *display;
static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct xdg_wm_base *wm_base;
static struct wp_presentation *presentation;

static struct wl_surface *surface;
static struct xdg_surface *xdg_surface;
static struct xdg_toplevel *toplevel;

#define NBUF 3
#define MAXS 8192

struct buffer {
    struct wl_buffer *wl;
    uint8_t *data;
    int busy;
    int stride;
};
static struct buffer bufs[NBUF];

static int W = 1600;
static int H = 900;
static int target = 600;
static int committed = 0;
static int presented = 0;
static int discarded = 0;
static int frame_ready = 1;
static int running = 1;
static int configured = 0;
static int fullscreen = 0;

static uint64_t pres_ts[MAXS];
static uint64_t commit_ts[MAXS];
static uint64_t refresh_ns_arr[MAXS];
static int n_pres = 0;
static uint64_t fill_ns_sum = 0;

struct rec {
    uint64_t commit_ns;
};

static void usage(FILE *f)
{
    fprintf(f,
            "usage: fpsprobe [width] [height] [frames] [fullscreen]\n"
            "\n"
            "  width/height  surface size (default 1600x900)\n"
            "  frames        frames to present (default 600, max %d)\n"
            "  fullscreen    1 to request fullscreen (default 0)\n"
            "\n"
            "Writes last.csv in the current directory.\n",
            MAXS);
}

static uint64_t now_ns(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ull + ts.tv_nsec;
}

static void on_alarm(int sig)
{
    (void)sig;
    running = 0;
}

static int create_shm_file(size_t size)
{
    char name[64];
    snprintf(name, sizeof name, "/fpsprobe-%d", getpid());
    int fd = shm_open(name, O_RDWR | O_CREAT | O_EXCL, 0600);
    if (fd < 0) {
        perror("shm_open");
        exit(1);
    }
    shm_unlink(name);
    if (ftruncate(fd, (off_t)size) < 0) {
        perror("ftruncate");
        exit(1);
    }
    return fd;
}

static void fill(struct buffer *b, int f)
{
    uint32_t color = 0xff000000u | ((f * 7) & 0xff) << 16 |
                     ((f * 13) & 0xff) << 8 | ((f * 29) & 0xff);
    for (int y = 0; y < H; y++) {
        uint32_t *row = (uint32_t *)(b->data + y * b->stride);
        for (int x = 0; x < W; x++)
            row[x] = color;
    }
    int bar = (f * 23) % W;
    for (int y = 0; y < H; y++) {
        uint32_t *row = (uint32_t *)(b->data + y * b->stride);
        for (int x = bar; x < bar + 48 && x < W; x++)
            row[x] = 0xffffffffu;
    }
}

static void fb_presented(void *data, struct wp_presentation_feedback *fb,
                         uint32_t sec_hi, uint32_t sec_lo, uint32_t tv_nsec,
                         uint32_t refresh, uint32_t seq_hi, uint32_t seq_lo,
                         uint32_t flags)
{
    (void)seq_hi;
    (void)seq_lo;
    (void)flags;
    struct rec *r = data;
    uint64_t t = (((uint64_t)sec_hi << 32) | sec_lo) * 1000000000ull + tv_nsec;
    if (n_pres < MAXS) {
        pres_ts[n_pres] = t;
        commit_ts[n_pres] = r->commit_ns;
        refresh_ns_arr[n_pres] = refresh;
        n_pres++;
    }
    presented++;
    free(r);
    wp_presentation_feedback_destroy(fb);
}

static void fb_discarded(void *data, struct wp_presentation_feedback *fb)
{
    free(data);
    discarded++;
    wp_presentation_feedback_destroy(fb);
}

static const struct wp_presentation_feedback_listener fb_listener = {
    .presented = fb_presented,
    .discarded = fb_discarded,
};

static void buf_release(void *data, struct wl_buffer *wl_buffer)
{
    (void)wl_buffer;
    ((struct buffer *)data)->busy = 0;
}

static const struct wl_buffer_listener buf_listener = {
    .release = buf_release,
};

static void frame_done(void *data, struct wl_callback *cb, uint32_t t)
{
    (void)data;
    (void)t;
    wl_callback_destroy(cb);
    frame_ready = 1;
}

static const struct wl_callback_listener frame_listener = {
    .done = frame_done,
};

static void commit_now(void)
{
    int idx = -1;
    for (int i = 0; i < NBUF; i++) {
        if (!bufs[i].busy) {
            idx = i;
            break;
        }
    }
    if (idx < 0 || !frame_ready || !running || !configured || committed >= target)
        return;

    struct buffer *b = &bufs[idx];
    uint64_t t0 = now_ns();
    fill(b, committed);
    fill_ns_sum += now_ns() - t0;
    b->busy = 1;
    frame_ready = 0;

    struct rec *r = calloc(1, sizeof *r);
    if (!r) {
        perror("calloc");
        exit(1);
    }
    r->commit_ns = now_ns();

    wl_surface_attach(surface, b->wl, 0, 0);
    wl_surface_damage_buffer(surface, 0, 0, W, H);
    struct wp_presentation_feedback *fb =
        wp_presentation_feedback(presentation, surface);
    wp_presentation_feedback_add_listener(fb, &fb_listener, r);

    struct wl_callback *cb = wl_surface_frame(surface);
    wl_callback_add_listener(cb, &frame_listener, NULL);

    wl_surface_commit(surface);
    committed++;
}

static void wm_ping(void *data, struct xdg_wm_base *wm, uint32_t serial)
{
    (void)data;
    xdg_wm_base_pong(wm, serial);
}

static const struct xdg_wm_base_listener wm_listener = { .ping = wm_ping };

static void xdg_surf_configure(void *data, struct xdg_surface *s,
                              uint32_t serial)
{
    (void)data;
    configured = 1;
    xdg_surface_ack_configure(s, serial);
}

static const struct xdg_surface_listener surf_listener = {
    .configure = xdg_surf_configure,
};

static void top_configure(void *data, struct xdg_toplevel *t, int32_t w,
                          int32_t h, struct wl_array *states)
{
    (void)data;
    (void)t;
    (void)w;
    (void)h;
    (void)states;
}

static void top_close(void *data, struct xdg_toplevel *t)
{
    (void)data;
    (void)t;
    running = 0;
}

static const struct xdg_toplevel_listener top_listener = {
    .configure = top_configure,
    .close = top_close,
};

static void reg_global(void *data, struct wl_registry *reg, uint32_t name,
                       const char *iface, uint32_t ver)
{
    (void)data;
    if (!strcmp(iface, wl_compositor_interface.name))
        compositor = wl_registry_bind(reg, name, &wl_compositor_interface,
                                      ver < 4 ? ver : 4);
    else if (!strcmp(iface, wl_shm_interface.name))
        shm = wl_registry_bind(reg, name, &wl_shm_interface, 1);
    else if (!strcmp(iface, xdg_wm_base_interface.name)) {
        wm_base = wl_registry_bind(reg, name, &xdg_wm_base_interface, 1);
        xdg_wm_base_add_listener(wm_base, &wm_listener, NULL);
    } else if (!strcmp(iface, wp_presentation_interface.name))
        presentation = wl_registry_bind(reg, name, &wp_presentation_interface, 1);
}

static void reg_remove(void *data, struct wl_registry *reg, uint32_t name)
{
    (void)data;
    (void)reg;
    (void)name;
}

static const struct wl_registry_listener reg_listener = {
    .global = reg_global,
    .global_remove = reg_remove,
};

static int cmpu64(const void *a, const void *b)
{
    uint64_t x = *(const uint64_t *)a;
    uint64_t y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

int main(int argc, char **argv)
{
    if (argc > 1 && (!strcmp(argv[1], "-h") || !strcmp(argv[1], "--help"))) {
        usage(stdout);
        return 0;
    }
    if (argc > 1)
        W = atoi(argv[1]);
    if (argc > 2)
        H = atoi(argv[2]);
    if (argc > 3)
        target = atoi(argv[3]);
    if (argc > 4)
        fullscreen = atoi(argv[4]);
    if (W < 1 || H < 1 || target < 3) {
        usage(stderr);
        return 1;
    }
    if (target > MAXS)
        target = MAXS;

    display = wl_display_connect(NULL);
    if (!display) {
        fprintf(stderr, "no Wayland display\n");
        return 1;
    }
    struct wl_registry *reg = wl_display_get_registry(display);
    wl_registry_add_listener(reg, &reg_listener, NULL);
    wl_display_roundtrip(display);
    if (!compositor || !shm || !wm_base || !presentation) {
        fprintf(stderr,
                "missing globals compositor=%p shm=%p wm=%p presentation=%p\n",
                (void *)compositor, (void *)shm, (void *)wm_base,
                (void *)presentation);
        return 1;
    }

    surface = wl_compositor_create_surface(compositor);
    xdg_surface = xdg_wm_base_get_xdg_surface(wm_base, surface);
    xdg_surface_add_listener(xdg_surface, &surf_listener, NULL);
    toplevel = xdg_surface_get_toplevel(xdg_surface);
    xdg_toplevel_add_listener(toplevel, &top_listener, NULL);
    xdg_toplevel_set_title(toplevel, "fpsprobe");
    xdg_toplevel_set_app_id(toplevel, "fpsprobe");
    if (fullscreen)
        xdg_toplevel_set_fullscreen(toplevel, NULL);
    wl_surface_commit(surface);

    int stride = W * 4;
    int size = stride * H;
    for (int i = 0; i < NBUF; i++) {
        int fd = create_shm_file((size_t)size);
        void *p = mmap(NULL, (size_t)size, PROT_READ | PROT_WRITE, MAP_SHARED,
                       fd, 0);
        if (p == MAP_FAILED) {
            perror("mmap");
            return 1;
        }
        struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, size);
        bufs[i].wl = wl_shm_pool_create_buffer(pool, 0, W, H, stride,
                                              WL_SHM_FORMAT_XRGB8888);
        wl_buffer_add_listener(bufs[i].wl, &buf_listener, &bufs[i]);
        wl_shm_pool_destroy(pool);
        close(fd);
        bufs[i].data = p;
        bufs[i].stride = stride;
        bufs[i].busy = 0;
    }

    signal(SIGALRM, on_alarm);
    alarm(45);
    while (running) {
        commit_now();
        if (committed >= target && presented + discarded >= committed)
            break;
        if (wl_display_dispatch(display) < 0) {
            if (errno == EINTR) {
                if (!running)
                    break;
            } else {
                fprintf(stderr, "dispatch error: %s\n", strerror(errno));
                break;
            }
        }
    }

    int n = n_pres;
    if (n < 3) {
        fprintf(stderr, "only %d presented frames (committed=%d discarded=%d)\n",
                n, committed, discarded);
        return 2;
    }

    uint64_t *intervals = calloc((size_t)(n - 1), sizeof(uint64_t));
    uint64_t *lat = calloc((size_t)n, sizeof(uint64_t));
    if (!intervals || !lat) {
        perror("calloc");
        return 1;
    }
    for (int i = 0; i < n; i++)
        lat[i] = pres_ts[i] - commit_ts[i];
    for (int i = 1; i < n; i++)
        intervals[i - 1] = pres_ts[i] - pres_ts[i - 1];

    uint64_t *si = calloc((size_t)(n - 1), sizeof(uint64_t));
    uint64_t *sl = calloc((size_t)n, sizeof(uint64_t));
    if (!si || !sl) {
        perror("calloc");
        return 1;
    }
    memcpy(si, intervals, (size_t)(n - 1) * sizeof(uint64_t));
    memcpy(sl, lat, (size_t)n * sizeof(uint64_t));
    qsort(si, (size_t)(n - 1), sizeof(uint64_t), cmpu64);
    qsort(sl, (size_t)n, sizeof(uint64_t), cmpu64);

    double sum = 0;
    double sumsq = 0;
    for (int i = 0; i < n - 1; i++) {
        double v = (double)intervals[i];
        sum += v;
        sumsq += v * v;
    }
    double mean = sum / (n - 1);
    double var = sumsq / (n - 1) - mean * mean;
    double sd = var > 0 ? sqrt(var) : 0;
    double med = (double)si[(n - 1) / 2];
    int drop1 = 0;
    int drop2 = 0;
    int fast = 0;
    for (int i = 0; i < n - 1; i++) {
        if ((double)intervals[i] > 1.5 * med)
            drop1++;
        if ((double)intervals[i] > 2.5 * med)
            drop2++;
        if ((double)intervals[i] < 0.5 * med)
            fast++;
    }
    double lat_sum = 0;
    for (int i = 0; i < n; i++)
        lat_sum += (double)lat[i];
    double lat_mean = lat_sum / n;
    double lat_sd = 0;
    for (int i = 0; i < n; i++) {
        double d = (double)lat[i] - lat_mean;
        lat_sd += d * d;
    }
    lat_sd = sqrt(lat_sd / n);
    double refresh = 0;
    for (int i = 0; i < n; i++)
        refresh += (double)refresh_ns_arr[i];
    refresh /= n;
    double dur = (double)(pres_ts[n - 1] - pres_ts[0]) / 1e9;

    printf("PROBE w=%d h=%d fullscreen=%d target=%d\n", W, H, fullscreen,
           target);
    printf("client_fill mean=%.3f ms\n",
           committed ? (double)fill_ns_sum / 1e6 / committed : 0.0);
    printf("presented=%d discarded=%d committed=%d\n", presented, discarded,
           committed);
    printf("refresh_reported=%.3f Hz (%.2f ns)\n",
           refresh > 0 ? 1e9 / refresh : 0, refresh);
    printf("duration=%.3f s  effective_fps=%.2f\n", dur, (n - 1) / dur);
    printf("interval mean=%.3f ms  median=%.3f ms  sd=%.3f ms  p95=%.3f  p99=%.3f  max=%.3f\n",
           mean / 1e6, med / 1e6, sd / 1e6,
           (double)si[(int)((n - 1) * 0.95)] / 1e6,
           (double)si[(int)((n - 1) * 0.99)] / 1e6,
           (double)si[n - 2] / 1e6);
    printf("late>1.5x=%d (%.2f%%)  late>2.5x=%d (%.2f%%)  early<0.5x=%d\n",
           drop1, 100.0 * drop1 / (n - 1), drop2,
           100.0 * drop2 / (n - 1), fast);
    printf("commit->photon mean=%.3f ms  sd=%.3f ms  p95=%.3f ms  p99=%.3f ms  max=%.3f ms\n",
           lat_mean / 1e6, lat_sd / 1e6,
           (double)sl[(int)(n * 0.95)] / 1e6,
           (double)sl[(int)(n * 0.99)] / 1e6,
           (double)sl[n - 1] / 1e6);

    FILE *csv = fopen("last.csv", "w");
    if (csv) {
        fprintf(csv, "idx,commit_ns,presented_ns,interval_ns,latency_ns\n");
        for (int i = 0; i < n; i++)
            fprintf(csv, "%d,%llu,%llu,%lld,%llu\n", i,
                    (unsigned long long)commit_ts[i],
                    (unsigned long long)pres_ts[i],
                    i ? (long long)(pres_ts[i] - pres_ts[i - 1]) : 0LL,
                    (unsigned long long)lat[i]);
        fclose(csv);
    }
    return 0;
}
