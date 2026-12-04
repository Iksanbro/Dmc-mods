// Bury the Light (DMC5 M19) — adaptive music engine.
//
// The whole track is decoded into memory (int16 stereo, native sample rate),
// so every loop / jump is sample-accurate and glitch-free.
//
// The track is split into ordered *sections*. A sequencer running on the audio
// thread decides, at musically meaningful points (section ends or bar-grid
// boundaries), whether to keep looping the current section, flow into the next
// one, skip ahead to the target section, or play the finale and end.
// The game side (Lua) only says "which section should we be at" (set_target),
// derived from the boss HP, and "the boss is dead" (finish).
#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace btl {

struct Section {
    double start = 0.0;      // seconds in the source file
    double end = 0.0;        // seconds; the section boundary (where loop/flow decisions happen)
    double loop_start = 0.0; // where a loop jumps back to (usually == start)
    bool loop = true;        // may this section repeat while waiting for the boss HP to drop?
    bool hold = false;       // never leave this section early: it always plays to its end first
};

struct Grid {
    double bpm = 150.0;          // <= 0 disables the grid (early jumps happen immediately)
    int beats_per_bar = 4;
    double origin = 0.0;         // a downbeat, seconds in the source file
    double quant_bars = 2.0;     // early jumps are quantized to this many bars
};

struct TransitionParams {
    double loop_pre = 0.025;     // crossfade before/after a loop point, seconds
    double loop_post = 0.025;
    double jump_pre = 0.8;       // crossfade before/after a jump between sections
    double jump_post = 0.8;
    double max_wait = 12.8;      // if the target is ahead and the current section ends later than this, jump early on the grid
    double end_fade = 3.0;       // fade-out after the last section of the finale
    double finale_wait = 26.0;   // after finish(): if the section right before the finale ends within this time, let it play out
    bool skip = true;            // jump straight to the target section instead of walking through every section
};

enum class Kind : int {
    None = 0,
    Start = 1,
    Continue = 2, // natural flow into the next section, no audio change
    Loop = 3,
    Jump = 4,
    Finale = 5,   // jump triggered by finish()
    End = 6,      // last section finished, fading out
    Stop = 7,
    Preview = 8,
};

enum class Status : int {
    Idle = 0,
    Decoding = 1,  // playable: decoded audio grows in the background
    Ready = 2,     // fully decoded
    ErrorOpen = -1,
    ErrorDevice = -2,
    ErrorMemory = -3,
};

// Chunked PCM store filled progressively by a decoder thread.
class PcmStore {
public:
    static constexpr int64_t kBlockFrames = 1 << 16;

    PcmStore() = default;
    ~PcmStore();
    PcmStore(const PcmStore&) = delete;
    PcmStore& operator=(const PcmStore&) = delete;

    void reset(int64_t max_frames);
    bool append(const int16_t* stereo, int64_t frames); // decoder thread only
    void finish() { complete_.store(true, std::memory_order_release); }

    int64_t decoded() const { return decoded_.load(std::memory_order_acquire); }
    bool complete() const { return complete_.load(std::memory_order_acquire); }
    int64_t capacity() const { return max_frames_; }

    // Reads one frame; silence outside of the decoded range.
    inline void read(int64_t frame, int64_t decoded, float& l, float& r) const {
        if (frame < 0 || frame >= decoded) {
            l = r = 0.0f;
            return;
        }
        const int16_t* blk = blocks_[(size_t)(frame / kBlockFrames)];
        const int64_t i = (frame % kBlockFrames) * 2;
        constexpr float k = 1.0f / 32768.0f;
        l = blk[i] * k;
        r = blk[i + 1] * k;
    }

private:
    std::vector<int16_t*> blocks_; // fixed size, never reallocated while playing
    int64_t max_frames_ = 0;
    int64_t write_pos_ = 0;
    std::atomic<int64_t> decoded_{0};
    std::atomic<bool> complete_{false};
};

class MusicEngine {
public:
    explicit MusicEngine(bool use_device = true);
    ~MusicEngine();

    // ---- loading (game thread) ----
    // Path is UTF-8. Relative paths are resolved against the game directory on Windows.
    bool open(const std::string& path_utf8);
    void unload();
    Status status() const { return (Status)status_.load(); }
    uint32_t sample_rate() const { return sample_rate_.load(); }
    double length_seconds() const;
    double decoded_seconds() const;
    bool wait_decoded(int timeout_ms); // for tests

    // ---- configuration (game thread) ----
    void clear_sections();
    int add_section(const Section& s); // returns 0-based index
    void set_grid(const Grid& g);
    void set_transitions(const TransitionParams& t);

    // ---- control (game thread) ----
    // Starts the sequencer in `section`. `at` (seconds, source time) may start somewhere inside
    // the section instead of its beginning, e.g. a few seconds before its loop point.
    void play(int section, double fade_in, double at = -1.0);
    // urgent: move on at the next grid boundary even if the current section ends soon
    // (normally the engine waits up to max_wait seconds for the section's natural end).
    void set_target(int section, bool urgent = false);
    void finish(int finale_section);
    void stop(double fade);
    void preview(double start, double end);
    void set_volume(double v);
    void set_paused(bool paused);
    void set_mute_unfocused(bool mute);

    // ---- state (any thread) ----
    double position() const;          // seconds, source time of the leading voice
    int current_section() const { return cur_pub_.load(); }
    int target_section() const { return target_pub_.load(); }
    bool playing() const { return playing_pub_.load(); }
    bool finale() const { return finale_pub_.load(); }
    struct TransitionInfo {
        int kind;
        int from;
        int to;
        double at; // source seconds (boundary)
        int64_t serial;
    };
    TransitionInfo last_transition() const;

    // ---- rendering (audio thread or tests) ----
    void render(float* out, uint32_t frames); // interleaved stereo float

    // Test hook: called on every committed transition (audio thread).
    void set_transition_callback(void (*cb)(void*, const TransitionInfo&, int64_t output_frame), void* user) {
        transition_cb_ = cb;
        transition_user_ = user;
    }

    static std::string resolve_path(const std::string& path_utf8);
    static bool file_exists(const std::string& path_utf8);

private:
    struct Command {
        enum Type {
            SetSections,
            SetGrid,
            SetTransitions,
            Play,
            SetTarget,
            Finish,
            Stop,
            Preview,
            SetVolume,
            SetPaused,
            SetMuteUnfocused,
            Reset,
        } type;
        std::vector<Section> sections{};
        Grid grid{};
        TransitionParams tp{};
        int i = 0;
        double a = 0.0;
        double b = 0.0;
        bool flag = false;
    };

    struct Voice {
        bool active = false;
        int64_t pos = 0;         // source frame
        float gain = 0.0f;       // current gain
        float from = 0.0f;       // gain at fade start
        float to = 0.0f;         // gain at fade end
        int64_t fade_pos = 0;
        int64_t fade_len = 0;    // 0 => steady
        bool fade_in = false;    // shape of the curve
    };

    struct Plan {
        Kind kind = Kind::None;
        int64_t boundary = 0;   // lead-voice source frame where the musical event is aligned
        int64_t dest_pos = 0;   // source frame that coincides with the boundary after the jump
        int dest = -1;          // destination section
        int64_t pre = 0;        // crossfade frames before boundary
        int64_t post = 0;       // crossfade frames after boundary
    };

    void push(Command&& c);
    void drain_commands();
    void apply(Command& c);

    Plan compute_plan();
    void commit(const Plan& p);
    int64_t next_grid(int64_t from_frame) const;
    int64_t sec_to_frames(double s) const { return (int64_t)(s * (double)sr_ + 0.5); }
    bool contiguous(int a, int b) const;
    int alloc_voice();
    void start_fade(Voice& v, float to, int64_t len, bool fade_in);
    void fade_all(int64_t len);
    void note_transition(Kind k, int from, int to, int64_t boundary);
    void publish();
    static bool window_focused();

    bool start_device();
    void stop_device();
    void decode_thread_main(void* decoder);

    // devices / decoding
    bool use_device_;
    void* device_ = nullptr; // ma_device*
    std::thread decode_thread_;
    std::atomic<bool> decode_abort_{false};
    std::unique_ptr<PcmStore> pcm_;
    std::atomic<int> status_{(int)Status::Idle};
    std::atomic<uint32_t> sample_rate_{0};
    std::atomic<int64_t> total_frames_{0};

    // commands
    int shadow_sections_ = 0; // game-thread view of the number of sections
    std::mutex cmd_mtx_;
    std::vector<Command> cmd_queue_;
    std::vector<Command> cmd_work_;

    // audio-thread state
    int64_t sr_ = 48000;
    std::vector<Section> sec_;
    Grid grid_;
    TransitionParams tp_;
    std::array<Voice, 4> voices_{};
    int lead_ = -1;
    int cur_ = -1;
    // sticky early-jump boundary (see compute_plan)
    int64_t urgent_boundary_ = 0;
    int urgent_dest_ = -1;
    int urgent_section_ = -1;
    Kind urgent_kind_ = Kind::None;
    int target_ = -1;
    bool urgent_target_ = false;
    int finale_ = -1;
    bool finale_mode_ = false;
    bool ending_ = false;
    bool playing_ = false;
    bool preview_ = false;
    int64_t preview_end_ = -1;
    float master_ = 0.8f;
    float master_target_ = 0.8f;
    bool paused_ = false;
    bool mute_unfocused_ = true;
    float duck_ = 1.0f;
    int64_t focus_check_countdown_ = 0;
    bool focused_ = true;
    int64_t out_frame_ = 0;

    // published state
    std::atomic<int64_t> pos_pub_{0};
    std::atomic<int> cur_pub_{-1};
    std::atomic<int> target_pub_{-1};
    std::atomic<bool> playing_pub_{false};
    std::atomic<bool> finale_pub_{false};
    mutable std::mutex trans_mtx_;
    TransitionInfo last_{0, -1, -1, 0.0, 0};

    void (*transition_cb_)(void*, const TransitionInfo&, int64_t) = nullptr;
    void* transition_user_ = nullptr;
};

} // namespace btl
