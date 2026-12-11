/*
 * GTK4 reference program for tools/bench/run.sh.
 *
 * Draws exactly the same scene as `phantom-bench --scene labels`: a 1120x640
 * window containing a 20x15 grid of labels whose text changes every frame.
 * Measures, without external tooling:
 *
 *   startup        main() entry -> first frame completed
 *   frame interval first frame -> frame completion (GTK frame clock paced)
 *   cpu/frame      getrusage user+sys delta over the measured frames
 *   rss            VmHWM / VmRSS from /proc/self/status
 *   latency        a queued idle callback -> the frame that runs it
 *
 * The last number is the same definition the Phantom runtime reports for
 * `Runtime.postEvent`: queue -> presented frame, excluding kernel and
 * compositor transit.
 *
 * Build: cc main.c $(pkg-config --cflags --libs gtk4) -O2 -o gtk4-labels
 */
#include <gtk/gtk.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/resource.h>

#define COLS 20
#define ROWS 15
#define WARMUP 30
#define FRAMES 300

static GtkWidget *labels[ROWS][COLS];
static GtkWidget *win;
static long long intervals_ns[FRAMES + 128];
static int n_intervals = 0;
static long long latencies_ns[FRAMES + 128];
static int n_latencies = 0;
static int frame = 0;
static long long t_start = 0, t_first = 0, t_last = 0;
static long long cpu_first = 0, cpu_last = 0;
static long long pending_post = 0;
static int posted_total = 0;
static int done = 0;

static long long now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

static long long cpu_ns(void) {
    struct rusage ru;
    getrusage(RUSAGE_SELF, &ru);
    return ((long long)ru.ru_utime.tv_sec + ru.ru_stime.tv_sec) * 1000000000LL +
           ((long long)ru.ru_utime.tv_usec + ru.ru_stime.tv_usec) * 1000LL;
}

static unsigned long rss_kb(const char *key) {
    FILE *f = fopen("/proc/self/status", "r");
    char line[256];
    unsigned long v = 0;
    if (!f) return 0;
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, key, strlen(key))) {
            sscanf(line + strlen(key), "%lu", &v);
            break;
        }
    }
    fclose(f);
    return v;
}

static int cmp_ll(const void *a, const void *b) {
    long long x = *(const long long *)a, y = *(const long long *)b;
    return (x > y) - (x < y);
}

static double percentile(long long *v, int n, int p) {
    if (n <= 0) return 0;
    qsort(v, (size_t)n, sizeof *v, cmp_ll);
    int idx = (p * (n - 1) + 50) / 100;
    return (double)v[idx] / 1e6;
}

static gboolean post_idle(gpointer data) {
    (void)data;
    if (pending_post == 0) {
        pending_post = now_ns();
        posted_total++;
    }
    return G_SOURCE_REMOVE;
}

static void finish(void) {
    if (done) return;
    done = 1;
    double fmin = n_intervals ? 1e9 : 0, fmax = 0;
    for (int i = 0; i < n_intervals; i++) {
        double ms = (double)intervals_ns[i] / 1e6;
        if (ms < fmin) fmin = ms;
        if (ms > fmax) fmax = ms;
    }
    double p50 = percentile(intervals_ns, n_intervals, 50);
    double p95 = percentile(intervals_ns, n_intervals, 95);
    double p99 = percentile(intervals_ns, n_intervals, 99);
    double lp50 = percentile(latencies_ns, n_latencies, 50);
    double lp95 = percentile(latencies_ns, n_latencies, 95);
    double lp99 = percentile(latencies_ns, n_latencies, 99);
    int nlat = n_latencies;
    double cpu_ms = n_intervals ? (double)(cpu_last - cpu_first) / 1e6 / n_intervals : 0;
    double startup_ms = t_first ? (double)(t_first - t_start) / 1e6 : 0;

    printf("GTK4_METRICS {\"tool\":\"gtk4\",\"frames\":%d,\"startup_ms\":%.3f,"
           "\"cpu_ms_per_frame\":%.4f,\"rss_peak_kb\":%lu,\"rss_current_kb\":%lu,"
           "\"frame_ms\":{\"p50\":%.3f,\"p95\":%.3f,\"p99\":%.3f,\"min\":%.3f,\"max\":%.3f},",
           frame - 1, startup_ms, cpu_ms, rss_kb("VmHWM:"), rss_kb("VmRSS:"),
           p50, p95, p99, fmin, fmax);
    if (nlat == 0)
        printf("\"latency_ms\":null}\n");
    else
        printf("\"latency_ms\":{\"p50\":%.3f,\"p95\":%.3f,\"p99\":%.3f,\"n\":%d,\"posted\":%d}}\n",
               lp50, lp95, lp99, nlat, posted_total);
    fflush(stdout);
    if (win) gtk_window_close(GTK_WINDOW(win));
}

static gboolean on_tick(GtkWidget *w, GdkFrameClock *clock, gpointer data) {
    (void)clock;
    (void)data;
    long long t = now_ns();
    if (frame == 0) {
        t_first = t;
        cpu_first = cpu_ns();
        printf("READY\n");
        fflush(stdout);
    } else if (frame <= WARMUP + FRAMES) {
        intervals_ns[n_intervals++] = t - t_last;
    }
    t_last = t;
    cpu_last = cpu_ns();

    char buf[32];
    unsigned long f = (unsigned long)frame;
    for (int r = 0; r < ROWS; r++) {
        for (int c = 0; c < COLS; c++) {
            unsigned long n = (f * 2654435761UL + (unsigned long)r * 97UL + (unsigned long)c * 613UL) % 1000000UL;
            snprintf(buf, sizeof buf, "%06lu", n);
            gtk_label_set_text(GTK_LABEL(labels[r][c]), buf);
        }
    }

    if (pending_post) {
        latencies_ns[n_latencies++] = t - pending_post;
        pending_post = 0;
    }
    frame++;

    if (frame > WARMUP) {
        if ((frame - WARMUP) % 3 == 0) g_idle_add(post_idle, NULL);
    }
    if (frame > WARMUP + FRAMES) {
        finish();
        return G_SOURCE_REMOVE;
    }
    (void)w;
    return G_SOURCE_CONTINUE;
}

static void on_activate(GtkApplication *app, gpointer user_data) {
    (void)user_data;
    win = gtk_application_window_new(app);
    gtk_window_set_title(GTK_WINDOW(win), "gtk4-labels");
    gtk_window_set_default_size(GTK_WINDOW(win), 1120, 640);
    GtkWidget *grid = gtk_grid_new();
    gtk_grid_set_column_spacing(GTK_GRID(grid), 4);
    gtk_grid_set_row_spacing(GTK_GRID(grid), 4);
    for (int r = 0; r < ROWS; r++) {
        for (int c = 0; c < COLS; c++) {
            labels[r][c] = gtk_label_new("000000");
            gtk_widget_set_halign(labels[r][c], GTK_ALIGN_START);
            gtk_grid_attach(GTK_GRID(grid), labels[r][c], c, r, 1, 1);
        }
    }
    gtk_window_set_child(GTK_WINDOW(win), grid);
    gtk_window_present(GTK_WINDOW(win));
    gtk_widget_add_tick_callback(win, on_tick, NULL, NULL);
}

int main(int argc, char **argv) {
    t_start = now_ns();
    GtkApplication *app = gtk_application_new("dev.phantom.bench.gtk4", G_APPLICATION_DEFAULT_FLAGS);
    g_signal_connect(app, "activate", G_CALLBACK(on_activate), NULL);
    int status = g_application_run(G_APPLICATION(app), argc, argv);
    g_object_unref(app);
    return status;
}
