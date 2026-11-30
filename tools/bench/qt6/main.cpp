/*
 * Qt6 reference program for tools/bench/run.sh.
 *
 * Draws the same scene as `phantom-bench --scene labels` and the GTK4
 * reference: a 1120x640 window with a 20x15 grid of labels whose text changes
 * every frame. Measurements use the same definitions as the other two
 * programs (see tools/bench/gtk4/main.c):
 *
 *   startup        main() entry -> first completed paint
 *   frame interval paint completion -> paint completion (16 ms driver timer)
 *   cpu/frame      getrusage user+sys delta over the measured frames
 *   rss            VmHWM / VmRSS from /proc/self/status
 *   latency        queued callback -> the paint that runs it
 *
 * Build: g++ -fPIC main.cpp $(pkg-config --cflags --libs Qt6Widgets) -O2 -o qt6-labels
 */
#include <QApplication>
#include <QGridLayout>
#include <QLabel>
#include <QTimer>
#include <QWidget>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <algorithm>
#include <sys/resource.h>

static const int COLS = 20;
static const int ROWS = 15;
static const int WARMUP = 30;
static const int FRAMES = 300;

static QLabel *labels[ROWS][COLS];
static long long intervals_ns[FRAMES + 128];
static int n_intervals = 0;
static long long latencies_ns[FRAMES + 128];
static int n_latencies = 0;
static int frame = 0;
static long long t_start = 0, t_first = 0, t_last = 0;
static long long cpu_first = 0, cpu_last = 0;
static long long pending_post = 0;
static int posted_total = 0;
static bool done = false;

static long long now_ns() {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

static long long cpu_ns() {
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

static double percentile(long long *v, int n, int p) {
    if (n <= 0) return 0;
    std::sort(v, v + n);
    int idx = (p * (n - 1) + 50) / 100;
    return (double)v[idx] / 1e6;
}

class BenchWidget : public QWidget {
public:
    explicit BenchWidget(QWidget *parent = nullptr) : QWidget(parent) {
        auto *grid = new QGridLayout(this);
        grid->setSpacing(4);
        for (int r = 0; r < ROWS; r++) {
            for (int c = 0; c < COLS; c++) {
                labels[r][c] = new QLabel("000000", this);
                labels[r][c]->setAlignment(Qt::AlignLeft | Qt::AlignVCenter);
                grid->addWidget(labels[r][c], r, c);
            }
        }
        // One timer drives both the scene update and the frame request, the
        // way a GTK frame clock tick does. Measuring inside paintEvent keeps
        // the interval comparable with the other two programs.
        timer = new QTimer(this);
        connect(timer, &QTimer::timeout, this, [this]() {
            step();
            update();
        });
        timer->start(16);
    }

    void step() {
        char buf[32];
        unsigned long f = (unsigned long)frame;
        for (int r = 0; r < ROWS; r++) {
            for (int c = 0; c < COLS; c++) {
                unsigned long n = (f * 2654435761UL + (unsigned long)r * 97UL + (unsigned long)c * 613UL) % 1000000UL;
                snprintf(buf, sizeof buf, "%06lu", n);
                labels[r][c]->setText(QString::fromLatin1(buf));
            }
        }
    }

protected:
    void paintEvent(QPaintEvent *) override {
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

        if (pending_post) {
            latencies_ns[n_latencies++] = t - pending_post;
            pending_post = 0;
        }
        frame++;

        if (frame > WARMUP && (frame - WARMUP) % 3 == 0) {
            QTimer::singleShot(0, this, [this]() {
                if (pending_post == 0) {
                    pending_post = now_ns();
                    posted_total++;
                }
            });
        }
        if (frame > WARMUP + FRAMES) finish();
    }

    void finish() {
        if (done) return;
        done = true;
        double fmin = n_intervals ? 1e9 : 0, fmax = 0;
        for (int i = 0; i < n_intervals; i++) {
            double ms = (double)intervals_ns[i] / 1e6;
            fmin = std::min(fmin, ms);
            fmax = std::max(fmax, ms);
        }
        // Percentiles re-sort in place; keep min/max first.
        double p50 = percentile(intervals_ns, n_intervals, 50);
        double p95 = percentile(intervals_ns, n_intervals, 95);
        double p99 = percentile(intervals_ns, n_intervals, 99);
        int nlat = n_latencies;
        double lp50 = percentile(latencies_ns, nlat, 50);
        double lp95 = percentile(latencies_ns, nlat, 95);
        double lp99 = percentile(latencies_ns, nlat, 99);
        double cpu_ms = n_intervals ? (double)(cpu_last - cpu_first) / 1e6 / n_intervals : 0;
        double startup_ms = t_first ? (double)(t_first - t_start) / 1e6 : 0;

        printf("QT6_METRICS {\"tool\":\"qt6\",\"frames\":%d,\"startup_ms\":%.3f,"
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
        // Quit from the event loop, not from inside paintEvent.
        QTimer::singleShot(0, qApp, &QCoreApplication::quit);
    }

private:
    QTimer *timer;
};

int main(int argc, char **argv) {
    t_start = now_ns();
    QApplication app(argc, argv);
    BenchWidget w;
    w.resize(1120, 640);
    w.setWindowTitle("qt6-labels");
    w.show();
    return app.exec();
}
