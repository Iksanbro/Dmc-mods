// Offline tests for the adaptive music engine (no audio device needed).
//
// A synthetic "song" is generated: 150 BPM clicks on every beat (with an accented
// downbeat) plus a sustained tone whose pitch identifies the section. The engine
// renders a scripted boss fight; the test then checks that:
//   * every loop / jump / finale transition lands on the bar grid,
//   * the beat never stutters in the *rendered output* (inter-onset intervals stay 0.4 s),
//   * crossfades never produce discontinuities (clicks),
//   * the section order follows the boss HP targets and the finale ends the track.
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "music_engine.hpp"

using btl::MusicEngine;

namespace {

constexpr int kSR = 44100;
constexpr double kBpm = 150.0;
constexpr double kBeat = 60.0 / kBpm;  // 0.4 s
constexpr double kOrigin = 0.65;       // first downbeat, like the real track
constexpr double kTwoBars = 8 * kBeat; // 3.2 s

int g_failures = 0;
#define CHECK(cond, ...)                                                                                               \
    do {                                                                                                               \
        if (!(cond)) {                                                                                                 \
            std::printf("  FAIL %s:%d: ", __FILE__, __LINE__);                                                         \
            std::printf(__VA_ARGS__);                                                                                  \
            std::printf("\n");                                                                                         \
            ++g_failures;                                                                                              \
        }                                                                                                              \
    } while (0)

void write_wav(const std::string& path, const std::vector<int16_t>& stereo, int sr) {
    FILE* f = std::fopen(path.c_str(), "wb");
    assert(f);
    const uint32_t data_bytes = (uint32_t)(stereo.size() * 2);
    auto u32 = [&](uint32_t v) { std::fwrite(&v, 4, 1, f); };
    auto u16 = [&](uint16_t v) { std::fwrite(&v, 2, 1, f); };
    std::fwrite("RIFF", 1, 4, f);
    u32(36 + data_bytes);
    std::fwrite("WAVEfmt ", 1, 8, f);
    u32(16);
    u16(1);
    u16(2);
    u32((uint32_t)sr);
    u32((uint32_t)sr * 4);
    u16(4);
    u16(16);
    std::fwrite("data", 1, 4, f);
    u32(data_bytes);
    std::fwrite(stereo.data(), 2, stereo.size(), f);
    std::fclose(f);
}

struct SecDef {
    double start, end;
    bool loop;
};

// sections on the 2-bar grid, last one ends at the end of the file
std::vector<SecDef> make_sections() {
    std::vector<SecDef> s;
    const int units[] = {6, 4, 4, 5, 4, 6, 4, 6}; // lengths in 2-bar units (section 1 also has the 0.65 s pickup)
    double start = 0.0;
    double end = kOrigin;
    for (int i = 0; i < 8; ++i) {
        end += units[i] * kTwoBars;
        s.push_back({start, end, i != 1 && i != 7});
        start = end;
    }
    return s;
}

std::vector<int16_t> make_song(const std::vector<SecDef>& secs, double length, bool clicks, bool tones) {
    const int64_t n = (int64_t)(length * kSR);
    std::vector<int16_t> pcm((size_t)n * 2);
    double phase = 0.0; // phase-continuous tone, so the source itself has no discontinuities
    for (int64_t i = 0; i < n; ++i) {
        const double t = (double)i / kSR;
        int sec = 0;
        for (int k = 0; k < (int)secs.size(); ++k) {
            if (t >= secs[(size_t)k].start) sec = k;
        }
        double v = 0.0;
        if (tones) {
            const double f = 220.0 * std::pow(2.0, sec / 12.0 * 2.0);
            phase += 2.0 * M_PI * f / kSR;
            v += 0.25 * std::sin(phase);
        }
        if (clicks && t >= kOrigin) {
            const double since = std::fmod(t - kOrigin, kBeat);
            if (since < 0.004) v += 0.7 * (1.0 - since / 0.004);
        }
        const int16_t s = (int16_t)std::lrint(std::clamp(v, -1.0, 1.0) * 32000.0);
        pcm[(size_t)i * 2] = s;
        pcm[(size_t)i * 2 + 1] = s;
    }
    return pcm;
}

struct Log {
    struct T {
        MusicEngine::TransitionInfo info;
        int64_t out;
    };
    std::vector<T> items;
    static void cb(void* u, const MusicEngine::TransitionInfo& i, int64_t out) {
        static_cast<Log*>(u)->items.push_back({i, out});
    }
};

const char* kind_name(int k) {
    static const char* names[] = {"None", "Start", "Continue", "Loop", "Jump", "Finale", "End", "Stop", "Preview"};
    return (k >= 0 && k <= 8) ? names[k] : "?";
}

bool on_grid(double t) {
    const double k = (t - kOrigin) / kTwoBars;
    return std::fabs(k - std::round(k)) * kTwoBars < 0.0005;
}

struct Scenario {
    std::string name;
    std::vector<std::pair<double, int>> targets; // output time -> target (1-based)
    double finish_at = -1.0;
    int finale = 0; // 1-based
    double duration = 0.0;
};

void configure(MusicEngine& e, const std::vector<SecDef>& secs, size_t count) {
    e.clear_sections();
    for (size_t i = 0; i < count; ++i) {
        btl::Section s;
        s.start = secs[i].start;
        s.end = secs[i].end;
        s.loop_start = std::max(secs[i].start, kOrigin); // loop points must sit on the bar grid
        s.loop = secs[i].loop;
        e.add_section(s);
    }
    btl::Grid g;
    g.bpm = kBpm;
    g.origin = kOrigin;
    g.beats_per_bar = 4;
    g.quant_bars = 2;
    e.set_grid(g);
    btl::TransitionParams tp;
    tp.max_wait = 6.4;
    e.set_transitions(tp);
    e.set_volume(1.0);
}

std::vector<float> run(MusicEngine& e, const Scenario& sc, Log& log, std::vector<int>& section_trace) {
    std::vector<float> out;
    const int block = 441; // 10 ms, like a game frame driving set_target
    float buf[441 * 2];
    size_t ti = 0;
    bool finished = false;
    e.play(0, 0.01);
    for (int64_t f = 0; f < (int64_t)(sc.duration * kSR); f += block) {
        const double t = (double)f / kSR;
        while (ti < sc.targets.size() && sc.targets[ti].first <= t) {
            e.set_target(sc.targets[ti].second - 1);
            ++ti;
        }
        if (!finished && sc.finish_at >= 0 && t >= sc.finish_at) {
            e.finish(sc.finale - 1);
            finished = true;
        }
        e.render(buf, block);
        out.insert(out.end(), buf, buf + block * 2);
        section_trace.push_back(e.current_section());
    }
    (void)log;
    return out;
}

void check_beats(const std::vector<float>& out, const char* label) {
    // onset detection on the left channel: rising edge above 0.5 after >= 0.2 s of quiet
    std::vector<double> onsets;
    int64_t last = -kSR;
    for (size_t i = 0; i + 1 < out.size() / 2; ++i) {
        const float v = out[i * 2];
        if (v > 0.6f && (int64_t)i - last > kSR / 5) {
            onsets.push_back((double)i / kSR);
            last = (int64_t)i;
        }
    }
    int bad = 0;
    double worst = 0.0;
    for (size_t i = 1; i < onsets.size(); ++i) {
        const double d = onsets[i] - onsets[i - 1];
        const double err = std::fabs(d - kBeat);
        if (err > 0.0025) {
            if (bad < 5) std::printf("  beat glitch at %.3f s: interval %.4f s\n", onsets[i], d);
            ++bad;
        }
        worst = std::max(worst, err);
    }
    std::printf("  [%s] %zu beats rendered, worst interval error %.2f ms\n", label, onsets.size(), worst * 1000.0);
    CHECK(onsets.size() > 10, "too few beats detected");
    CHECK(bad == 0, "%d beat intervals off the 150 BPM grid", bad);
}

void check_smooth(const std::vector<float>& out, const char* label) {
    double worst = 0.0;
    size_t at = 0;
    for (size_t i = 1; i < out.size() / 2; ++i) {
        const double d = std::fabs(out[i * 2] - out[(i - 1) * 2]);
        if (d > worst) {
            worst = d;
            at = i;
        }
    }
    // a 0.25-amplitude tone of <= 700 Hz moves at most ~0.025 per sample; a hard cut would jump up to 0.5
    std::printf("  [%s] max sample step %.4f at %.3f s\n", label, worst, (double)at / kSR);
    CHECK(worst < 0.035, "discontinuity %.4f at %.3f s", worst, (double)at / kSR);
}

} // namespace

int main(int argc, char** argv) {
    const std::string dir = argc > 1 ? argv[1] : ".";
    const auto secs = make_sections();
    const double length = secs.back().end + 4.0;
    std::printf("synthetic sections:\n");
    for (size_t i = 0; i < secs.size(); ++i) {
        std::printf("  %zu: %7.3f - %7.3f %s\n", i + 1, secs[i].start, secs[i].end, secs[i].loop ? "loop" : "");
    }

    const std::string clicks_path = dir + "/synthetic_clicks.wav";
    const std::string tones_path = dir + "/synthetic_tones.wav";
    write_wav(clicks_path, make_song(secs, length, true, false), kSR);
    write_wav(tones_path, make_song(secs, length, false, true), kSR);

    // ---- 1. Dante-like fight: HP drops in steps, some fast (skips), then the boss dies
    Scenario dante;
    dante.name = "dante";
    dante.targets = {{0.0, 1}, {9.0, 2}, {30.0, 3}, {33.0, 6}, {80.0, 7}};
    dante.finish_at = 95.0;
    dante.finale = 8;
    dante.duration = 150.0;

    // ---- 2. Vergil-like fight: only the first 5 sections, finale = last of them
    Scenario vergil;
    vergil.name = "vergil";
    vergil.targets = {{0.0, 1}, {40.0, 2}, {41.0, 3}, {70.0, 4}};
    vergil.finish_at = 72.0;
    vergil.finale = 5;
    vergil.duration = 120.0;

    struct Case {
        Scenario sc;
        size_t sections;
    } cases[] = {{dante, secs.size()}, {vergil, 5}};

    for (auto& c : cases) {
        for (int pass = 0; pass < 2; ++pass) {
            const bool clicks = pass == 0;
            MusicEngine e(false);
            Log log;
            e.set_transition_callback(&Log::cb, &log);
            const bool ok = e.open(clicks ? clicks_path : tones_path);
            CHECK(ok, "open failed");
            CHECK(e.wait_decoded(5000), "decode failed");
            configure(e, secs, c.sections);
            std::vector<int> trace;
            const auto out = run(e, c.sc, log, trace);
            const std::string label = c.sc.name + (clicks ? "/clicks" : "/tones");
            std::printf("scenario %s:\n", label.c_str());

            if (clicks) {
                for (auto& it : log.items) {
                    std::printf("  out %8.3f s  %-8s %d -> %d  (boundary %.3f s)\n", (double)it.out / kSR,
                                kind_name(it.info.kind), it.info.from + 1, it.info.to + 1, it.info.at);
                    const int k = it.info.kind;
                    if (k == (int)btl::Kind::Loop || k == (int)btl::Kind::Jump || k == (int)btl::Kind::Finale ||
                        k == (int)btl::Kind::Continue) {
                        CHECK(on_grid(it.info.at), "transition boundary %.4f not on the grid", it.info.at);
                    }
                }
                // render only up to the end of the music for the beat check
                size_t end_frames = out.size() / 2;
                for (auto& it : log.items) {
                    if (it.info.kind == (int)btl::Kind::End) end_frames = (size_t)it.out;
                }
                check_beats(std::vector<float>(out.begin(), out.begin() + (long)end_frames * 2), label.c_str());

                // section order must never go backwards and must reach the finale
                int prev = 0, maxsec = 0;
                bool backwards = false;
                for (int s : trace) {
                    if (s >= 0 && s < prev) backwards = true;
                    if (s >= 0) prev = s;
                    maxsec = std::max(maxsec, s);
                }
                CHECK(!backwards, "section order went backwards");
                CHECK(maxsec + 1 == c.sc.finale, "finale section %d not reached (max %d)", c.sc.finale, maxsec + 1);
                CHECK(!e.playing(), "music still playing at the end of the scenario");
                bool ended = false;
                for (auto& it : log.items) ended = ended || it.info.kind == (int)btl::Kind::End;
                CHECK(ended, "no End transition");
            } else {
                check_smooth(out, label.c_str());
            }
            if (clicks) {
                std::vector<int16_t> pcm(out.size());
                for (size_t i = 0; i < out.size(); ++i) pcm[i] = (int16_t)std::lrint(out[i] * 32000.0f);
                write_wav(dir + "/render_" + c.sc.name + ".wav", pcm, kSR);
            }
        }
    }

    // ---- 3. Loop correctness: hold on a looping section for a long time
    {
        MusicEngine e(false);
        Log log;
        e.set_transition_callback(&Log::cb, &log);
        e.open(clicks_path);
        e.wait_decoded(5000);
        configure(e, secs, secs.size());
        Scenario hold;
        hold.name = "hold";
        hold.targets = {{0.0, 3}};
        hold.duration = 80.0;
        std::vector<int> trace;
        // start directly in section 3, never change target
        std::vector<float> out;
        float buf[512 * 2];
        e.play(2, 0.01);
        for (int i = 0; i < (int)(hold.duration * kSR / 512); ++i) {
            e.render(buf, 512);
            out.insert(out.end(), buf, buf + 1024);
            trace.push_back(e.current_section());
        }
        int loops = 0;
        for (auto& it : log.items) loops += it.info.kind == (int)btl::Kind::Loop;
        std::printf("scenario hold: %d loops of section 3\n", loops);
        CHECK(loops >= 5, "expected the section to loop, got %d loops", loops);
        bool stayed = true;
        for (int s : trace) stayed = stayed && s == 2;
        CHECK(stayed, "left the held section");
        check_beats(out, "hold");
    }

    // ---- 4. Pause holds the position
    {
        MusicEngine e(false);
        e.open(clicks_path);
        e.wait_decoded(5000);
        configure(e, secs, secs.size());
        float buf[512 * 2];
        e.play(0, 0.01);
        for (int i = 0; i < 100; ++i) e.render(buf, 512);
        e.set_paused(true);
        for (int i = 0; i < 50; ++i) e.render(buf, 512); // fade out (0.15 s)
        const double p0 = e.position();
        for (int i = 0; i < 200; ++i) e.render(buf, 512);
        const double p1 = e.position();
        float peak = 0.0f;
        for (float v : buf) peak = std::max(peak, std::fabs(v));
        std::printf("scenario pause: position %.3f -> %.3f, peak %.4f\n", p0, p1, peak);
        CHECK(std::fabs(p1 - p0) < 1e-9, "position moved while paused");
        CHECK(peak == 0.0f, "audio while paused");
        e.set_paused(false);
        for (int i = 0; i < 50; ++i) e.render(buf, 512);
        CHECK(e.position() > p1, "did not resume");
    }

    // ---- 5. Second fight phase: urgent entrance + a "hold" section that always plays to its end
    for (int pass = 0; pass < 2; ++pass) {
        const bool clicks = pass == 0;
        MusicEngine e(false);
        Log log;
        e.set_transition_callback(&Log::cb, &log);
        e.open(clicks ? clicks_path : tones_path);
        e.wait_decoded(5000);
        configure(e, secs, secs.size());
        // rebuild with section 6 as a one-shot "hold" section (like the final chorus after the cutscene)
        e.clear_sections();
        for (size_t i = 0; i < secs.size(); ++i) {
            btl::Section s;
            s.start = secs[i].start;
            s.end = secs[i].end;
            s.loop_start = std::max(secs[i].start, kOrigin);
            s.loop = secs[i].loop && i != 5;
            s.hold = i == 5;
            e.add_section(s);
        }
        float buf[441 * 2];
        std::vector<float> out;
        const double s3_len = secs[2].end - secs[2].start;
        e.play(2, 0.01);
        bool cued = false, retargeted = false;
        for (int64_t f = 0; f < (int64_t)(60.0 * kSR); f += 441) {
            const double t = (double)f / kSR;
            // 5.8 s before the end of section 3 (less than max_wait): the entrance must not wait for the end
            if (!cued && t >= s3_len - 5.8) {
                e.set_target(5, true);
                cued = true;
            }
            if (cued && !retargeted && e.current_section() == 5) {
                e.set_target(6); // HP dropped a lot during the chorus: still play it to the end
                retargeted = true;
            }
            e.render(buf, 441);
            out.insert(out.end(), buf, buf + 441 * 2);
        }
        int jump_into_6 = -1, leave_6 = -1;
        for (size_t i = 0; i < log.items.size(); ++i) {
            const auto& it = log.items[i].info;
            if (clicks) std::printf("  phase2: %-8s %d -> %d  (boundary %.3f s)\n", kind_name(it.kind), it.from + 1, it.to + 1, it.at);
            if (it.to == 5 && it.from == 2) jump_into_6 = (int)i;
            if (it.from == 5) leave_6 = (int)i;
        }
        CHECK(jump_into_6 >= 0, "urgent target did not reach section 6");
        if (jump_into_6 >= 0) {
            const auto& it = log.items[(size_t)jump_into_6].info;
            CHECK(it.kind == (int)btl::Kind::Jump, "entrance should be a jump");
            CHECK(it.at < secs[2].end - 0.5, "urgent entrance waited for the section end (%.3f vs %.3f)", it.at, secs[2].end);
            CHECK(on_grid(it.at), "urgent entrance not on the grid (%.4f)", it.at);
        }
        CHECK(leave_6 >= 0, "never left the hold section");
        if (leave_6 >= 0) {
            const auto& it = log.items[(size_t)leave_6].info;
            CHECK(std::fabs(it.at - secs[5].end) < 1e-3, "hold section left early at %.3f (end %.3f)", it.at, secs[5].end);
            CHECK(it.to == 6, "after the hold section the target (7) should play, got %d", it.to + 1);
        }
        if (clicks) {
            check_beats(out, "phase2");
        } else {
            check_smooth(out, "phase2");
        }
    }

    std::printf(g_failures ? "\n%d FAILURE(S)\n" : "\nALL TESTS PASSED\n", g_failures);
    return g_failures ? 1 : 0;
}
