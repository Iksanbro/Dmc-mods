#include "music_engine.hpp"

#include <algorithm>
#include <cmath>
#include <chrono>
#include <cstring>
#include <new>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <sys/stat.h>
#endif

#include "ma_config.h"
#include "miniaudio.h"

namespace btl {

namespace {
constexpr double kPi = 3.14159265358979323846;
constexpr int64_t kMinFade = 64; // frames; avoids clicks on hard cuts

#ifdef _WIN32
std::wstring utf8_to_wide(const std::string& s) {
    if (s.empty()) return {};
    const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), nullptr, 0);
    std::wstring w((size_t)n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n);
    return w;
}
std::string wide_to_utf8(const std::wstring& w) {
    if (w.empty()) return {};
    const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr);
    std::string s((size_t)n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), s.data(), n, nullptr, nullptr);
    return s;
}
#endif

bool is_absolute(const std::string& p) {
    if (p.empty()) return false;
    if (p[0] == '/' || p[0] == '\\') return true;
    return p.size() > 1 && p[1] == ':';
}

void data_callback(ma_device* device, void* out, const void* /*in*/, ma_uint32 frames) {
    static_cast<MusicEngine*>(device->pUserData)->render(static_cast<float*>(out), frames);
}
} // namespace

// ---------------------------------------------------------------------------
// PcmStore
// ---------------------------------------------------------------------------

PcmStore::~PcmStore() {
    for (auto* b : blocks_) delete[] b;
}

void PcmStore::reset(int64_t max_frames) {
    for (auto*& b : blocks_) {
        delete[] b;
        b = nullptr;
    }
    max_frames_ = max_frames;
    blocks_.assign((size_t)((max_frames + kBlockFrames - 1) / kBlockFrames), nullptr);
    write_pos_ = 0;
    decoded_.store(0);
    complete_.store(false);
}

bool PcmStore::append(const int16_t* stereo, int64_t frames) {
    while (frames > 0) {
        if (write_pos_ >= max_frames_) return false;
        const size_t bi = (size_t)(write_pos_ / kBlockFrames);
        if (blocks_[bi] == nullptr) {
            blocks_[bi] = new (std::nothrow) int16_t[(size_t)kBlockFrames * 2];
            if (blocks_[bi] == nullptr) return false;
        }
        const int64_t off = write_pos_ % kBlockFrames;
        const int64_t n = std::min<int64_t>({frames, kBlockFrames - off, max_frames_ - write_pos_});
        std::memcpy(blocks_[bi] + off * 2, stereo, (size_t)n * 2 * sizeof(int16_t));
        stereo += n * 2;
        frames -= n;
        write_pos_ += n;
        decoded_.store(write_pos_, std::memory_order_release);
    }
    return true;
}

// ---------------------------------------------------------------------------
// MusicEngine: loading
// ---------------------------------------------------------------------------

MusicEngine::MusicEngine(bool use_device) : use_device_(use_device) {}

MusicEngine::~MusicEngine() {
    unload();
}

std::string MusicEngine::resolve_path(const std::string& path) {
    if (is_absolute(path)) return path;
#ifdef _WIN32
    wchar_t buf[MAX_PATH * 4];
    const DWORD n = GetModuleFileNameW(nullptr, buf, (DWORD)(sizeof(buf) / sizeof(buf[0])));
    if (n == 0) return path;
    std::wstring dir(buf, n);
    const auto slash = dir.find_last_of(L"\\/");
    if (slash != std::wstring::npos) dir.resize(slash + 1);
    return wide_to_utf8(dir) + path;
#else
    return path;
#endif
}

bool MusicEngine::file_exists(const std::string& path) {
    const std::string full = resolve_path(path);
#ifdef _WIN32
    const DWORD a = GetFileAttributesW(utf8_to_wide(full).c_str());
    return a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY);
#else
    struct stat st {};
    return stat(full.c_str(), &st) == 0 && S_ISREG(st.st_mode);
#endif
}

bool MusicEngine::open(const std::string& path) {
    unload();

    const std::string full = resolve_path(path);
    auto* dec = new ma_decoder;
    ma_decoder_config cfg = ma_decoder_config_init(ma_format_s16, 2, 0);
#ifdef _WIN32
    const ma_result r = ma_decoder_init_file_w(utf8_to_wide(full).c_str(), &cfg, dec);
#else
    const ma_result r = ma_decoder_init_file(full.c_str(), &cfg, dec);
#endif
    if (r != MA_SUCCESS) {
        delete dec;
        status_.store((int)Status::ErrorOpen);
        return false;
    }

    const uint32_t sr = dec->outputSampleRate ? dec->outputSampleRate : 48000;
    sample_rate_.store(sr);
    sr_ = sr;
    total_frames_.store(0);

    pcm_ = std::make_unique<PcmStore>();
    pcm_->reset((int64_t)sr * 60 * 30); // up to 30 minutes, allocated lazily per block

    // Nothing renders right now (device stopped in unload()), reset the voices directly.
    for (auto& v : voices_) v = Voice{};
    lead_ = cur_ = -1;
    finale_mode_ = ending_ = playing_ = preview_ = false;
    publish();

    if (use_device_ && !start_device()) {
        ma_decoder_uninit(dec);
        delete dec;
        pcm_.reset();
        status_.store((int)Status::ErrorDevice);
        return false;
    }

    status_.store((int)Status::Decoding);
    decode_abort_.store(false);
    decode_thread_ = std::thread([this, dec] { decode_thread_main(dec); });
    return true;
}

void MusicEngine::decode_thread_main(void* p) {
    auto* dec = static_cast<ma_decoder*>(p);
    constexpr ma_uint64 kChunk = 16384;
    std::vector<int16_t> buf((size_t)kChunk * 2);
    bool ok = true;
    while (!decode_abort_.load()) {
        ma_uint64 got = 0;
        const ma_result r = ma_decoder_read_pcm_frames(dec, buf.data(), kChunk, &got);
        if (got > 0 && !pcm_->append(buf.data(), (int64_t)got)) {
            ok = pcm_->decoded() >= pcm_->capacity(); // capacity reached is fine, OOM is not
            break;
        }
        if (r != MA_SUCCESS || got < kChunk) break;
    }
    total_frames_.store(pcm_->decoded());
    pcm_->finish();
    ma_decoder_uninit(dec);
    delete dec;
    int expected = (int)Status::Decoding;
    status_.compare_exchange_strong(expected, ok ? (int)Status::Ready : (int)Status::ErrorMemory);
}

void MusicEngine::unload() {
    stop_device();
    decode_abort_.store(true);
    if (decode_thread_.joinable()) decode_thread_.join();
    pcm_.reset();
    for (auto& v : voices_) v = Voice{};
    lead_ = cur_ = -1;
    finale_mode_ = ending_ = playing_ = preview_ = false;
    {
        std::lock_guard<std::mutex> lk(cmd_mtx_);
        // keep configuration commands, drop transport commands
        std::vector<Command> keep;
        for (auto& c : cmd_queue_) {
            if (c.type == Command::SetSections || c.type == Command::SetGrid || c.type == Command::SetTransitions ||
                c.type == Command::SetVolume || c.type == Command::SetMuteUnfocused) {
                keep.push_back(std::move(c));
            }
        }
        cmd_queue_.swap(keep);
    }
    status_.store((int)Status::Idle);
    total_frames_.store(0);
    publish();
}

bool MusicEngine::start_device() {
    auto* dev = new ma_device;
    ma_device_config cfg = ma_device_config_init(ma_device_type_playback);
    cfg.playback.format = ma_format_f32;
    cfg.playback.channels = 2;
    cfg.sampleRate = (ma_uint32)sr_;
    cfg.dataCallback = data_callback;
    cfg.pUserData = this;
    cfg.performanceProfile = ma_performance_profile_conservative;
    if (ma_device_init(nullptr, &cfg, dev) != MA_SUCCESS) {
        delete dev;
        return false;
    }
    if (ma_device_start(dev) != MA_SUCCESS) {
        ma_device_uninit(dev);
        delete dev;
        return false;
    }
    device_ = dev;
    return true;
}

void MusicEngine::stop_device() {
    if (device_ == nullptr) return;
    auto* dev = static_cast<ma_device*>(device_);
    ma_device_uninit(dev); // waits for the callback to return
    delete dev;
    device_ = nullptr;
}

double MusicEngine::length_seconds() const {
    const uint32_t sr = sample_rate_.load();
    if (sr == 0) return 0.0;
    const int64_t total = total_frames_.load();
    return (double)(total > 0 ? total : (pcm_ ? pcm_->decoded() : 0)) / sr;
}

double MusicEngine::decoded_seconds() const {
    const uint32_t sr = sample_rate_.load();
    if (sr == 0 || !pcm_) return 0.0;
    return (double)pcm_->decoded() / sr;
}

bool MusicEngine::wait_decoded(int timeout_ms) {
    for (int i = 0; i < timeout_ms; ++i) {
        const auto s = status();
        if (s == Status::Ready) return true;
        if ((int)s < 0) return false;
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    return false;
}

double MusicEngine::position() const {
    const uint32_t sr = sample_rate_.load();
    return sr ? (double)pos_pub_.load() / sr : 0.0;
}

MusicEngine::TransitionInfo MusicEngine::last_transition() const {
    std::lock_guard<std::mutex> lk(trans_mtx_);
    return last_;
}

// ---------------------------------------------------------------------------
// MusicEngine: commands
// ---------------------------------------------------------------------------

void MusicEngine::push(Command&& c) {
    std::lock_guard<std::mutex> lk(cmd_mtx_);
    if (use_device_ && device_ == nullptr) {
        // No audio thread exists: apply right away so the queue never grows unbounded.
        apply(c);
        return;
    }
    cmd_queue_.push_back(std::move(c));
}

void MusicEngine::drain_commands() {
    {
        std::unique_lock<std::mutex> lk(cmd_mtx_, std::try_to_lock);
        if (!lk.owns_lock()) return; // try again next callback, never block the audio thread
        cmd_work_.swap(cmd_queue_);
    }
    for (auto& c : cmd_work_) apply(c);
    cmd_work_.clear();
}

void MusicEngine::clear_sections() {
    Command c{Command::SetSections};
    shadow_sections_ = 0;
    push(std::move(c));
}

int MusicEngine::add_section(const Section& s) {
    Command c{Command::SetSections};
    c.flag = true; // append
    c.sections.push_back(s);
    push(std::move(c));
    return shadow_sections_++;
}

void MusicEngine::set_grid(const Grid& g) {
    Command c{Command::SetGrid};
    c.grid = g;
    push(std::move(c));
}

void MusicEngine::set_transitions(const TransitionParams& t) {
    Command c{Command::SetTransitions};
    c.tp = t;
    push(std::move(c));
}

void MusicEngine::play(int section, double fade_in, double at) {
    Command c{Command::Play};
    c.i = section;
    c.a = fade_in;
    c.b = at;
    push(std::move(c));
}

void MusicEngine::set_target(int section, bool urgent) {
    Command c{Command::SetTarget};
    c.i = section;
    c.flag = urgent;
    push(std::move(c));
}

void MusicEngine::finish(int finale_section) {
    Command c{Command::Finish};
    c.i = finale_section;
    push(std::move(c));
}

void MusicEngine::stop(double fade) {
    Command c{Command::Stop};
    c.a = fade;
    push(std::move(c));
}

void MusicEngine::preview(double start, double end) {
    Command c{Command::Preview};
    c.a = start;
    c.b = end;
    push(std::move(c));
}

void MusicEngine::set_volume(double v) {
    Command c{Command::SetVolume};
    c.a = v;
    push(std::move(c));
}

void MusicEngine::set_paused(bool paused) {
    Command c{Command::SetPaused};
    c.flag = paused;
    push(std::move(c));
}

void MusicEngine::set_mute_unfocused(bool mute) {
    Command c{Command::SetMuteUnfocused};
    c.flag = mute;
    push(std::move(c));
}

void MusicEngine::apply(Command& c) {
    switch (c.type) {
    case Command::SetSections:
        if (c.flag) {
            sec_.insert(sec_.end(), c.sections.begin(), c.sections.end());
        } else {
            sec_.clear();
            if (playing_ && !preview_) {
                fade_all(sec_to_frames(0.3));
                ending_ = true;
            }
            cur_ = -1;
        }
        break;
    case Command::SetGrid:
        grid_ = c.grid;
        break;
    case Command::SetTransitions:
        tp_ = c.tp;
        break;
    case Command::Play: {
        if (sec_.empty()) break;
        const int s = std::clamp(c.i, 0, (int)sec_.size() - 1);
        fade_all(sec_to_frames(0.05));
        const int vi = alloc_voice();
        Voice& nv = voices_[(size_t)vi];
        nv = Voice{};
        nv.active = true;
        nv.pos = sec_to_frames(c.b >= 0.0 ? c.b : sec_[(size_t)s].start);
        start_fade(nv, 1.0f, std::max<int64_t>(kMinFade, sec_to_frames(c.a)), true);
        lead_ = vi;
        const int from = cur_;
        cur_ = s;
        target_ = s;
        finale_ = -1;
        finale_mode_ = ending_ = preview_ = false;
        playing_ = true;
        note_transition(Kind::Start, from, s, nv.pos);
        break;
    }
    case Command::SetTarget:
        target_ = c.i;
        urgent_target_ = c.flag;
        break;
    case Command::Finish:
        if (!playing_ || preview_ || sec_.empty()) break;
        finale_ = std::clamp(c.i, 0, (int)sec_.size() - 1);
        finale_mode_ = true;
        break;
    case Command::Stop:
        if (!playing_) break;
        fade_all(std::max<int64_t>(kMinFade, sec_to_frames(c.a)));
        ending_ = true;
        note_transition(Kind::Stop, cur_, -1, lead_ >= 0 ? voices_[(size_t)lead_].pos : 0);
        break;
    case Command::Preview: {
        fade_all(sec_to_frames(0.05));
        const int vi = alloc_voice();
        Voice& nv = voices_[(size_t)vi];
        nv = Voice{};
        nv.active = true;
        nv.pos = sec_to_frames(std::max(0.0, c.a));
        start_fade(nv, 1.0f, sec_to_frames(0.02), true);
        lead_ = vi;
        cur_ = -1;
        for (int i = 0; i < (int)sec_.size(); ++i) {
            if (c.a >= sec_[(size_t)i].start && c.a < sec_[(size_t)i].end) cur_ = i;
        }
        preview_ = true;
        preview_end_ = c.b > c.a ? sec_to_frames(c.b) : -1;
        finale_mode_ = ending_ = false;
        playing_ = true;
        note_transition(Kind::Preview, -1, cur_, nv.pos);
        break;
    }
    case Command::SetVolume:
        master_target_ = (float)std::clamp(c.a, 0.0, 2.0);
        break;
    case Command::SetPaused:
        paused_ = c.flag;
        break;
    case Command::SetMuteUnfocused:
        mute_unfocused_ = c.flag;
        break;
    case Command::Reset:
        break;
    }
    if (c.type == Command::Play || c.type == Command::Preview || c.type == Command::Stop || c.type == Command::Finish ||
        c.type == Command::SetSections) {
        urgent_dest_ = -1;
        urgent_target_ = false;
    }
}

// ---------------------------------------------------------------------------
// MusicEngine: sequencer
// ---------------------------------------------------------------------------

bool MusicEngine::contiguous(int a, int b) const {
    if (a < 0 || b < 0 || a >= (int)sec_.size() || b >= (int)sec_.size()) return false;
    return std::llabs(sec_to_frames(sec_[(size_t)b].start) - sec_to_frames(sec_[(size_t)a].end)) <= 1;
}

int64_t MusicEngine::next_grid(int64_t f) const {
    if (grid_.bpm <= 0.0 || grid_.beats_per_bar <= 0 || grid_.quant_bars <= 0.0) return f;
    const double q = grid_.quant_bars * grid_.beats_per_bar * 60.0 / grid_.bpm * (double)sr_;
    const double o = grid_.origin * (double)sr_;
    const double k = std::ceil(((double)f - o) / q - 1e-9);
    return (int64_t)std::llround(o + k * q);
}

MusicEngine::Plan MusicEngine::compute_plan() {
    Plan p;
    const int n = (int)sec_.size();
    if (cur_ < 0 || cur_ >= n || lead_ < 0) return p;

    const int64_t L = voices_[(size_t)lead_].pos;
    const Section& s = sec_[(size_t)cur_];
    const int64_t E = sec_to_frames(s.end);
    const bool last = cur_ == n - 1;
    const int64_t loop_pre = sec_to_frames(tp_.loop_pre);
    const int64_t loop_post = sec_to_frames(tp_.loop_post);
    const int64_t jpre = sec_to_frames(tp_.jump_pre);
    const int64_t jpost = sec_to_frames(tp_.jump_post);
    const int64_t max_wait = sec_to_frames(tp_.max_wait);

    auto natural = [&](int dest) {
        Plan q;
        q.boundary = E;
        q.dest = dest;
        if (dest == cur_ + 1 && contiguous(cur_, dest)) {
            q.kind = Kind::Continue;
            q.dest_pos = E;
        } else {
            q.kind = finale_mode_ ? Kind::Finale : Kind::Jump;
            q.dest_pos = sec_to_frames(sec_[(size_t)dest].start);
            q.pre = jpre;
            q.post = jpost;
        }
        return q;
    };
    auto end_plan = [&] {
        Plan q;
        q.kind = Kind::End;
        q.boundary = E;
        q.post = sec_to_frames(tp_.end_fade);
        return q;
    };
    auto urgent = [&](int dest, Kind kind) {
        // Sticky: once a grid boundary has been chosen keep it, otherwise the boundary
        // would keep sliding forward as the playhead approaches it.
        if (urgent_dest_ != dest || urgent_section_ != cur_ || urgent_kind_ != kind || urgent_boundary_ - jpre < L - 1) {
            urgent_boundary_ = next_grid(L + jpre + kMinFade);
            urgent_dest_ = dest;
            urgent_section_ = cur_;
            urgent_kind_ = kind;
        }
        if (urgent_boundary_ >= E) return natural(dest);
        Plan q;
        q.kind = kind;
        q.boundary = urgent_boundary_;
        q.dest = dest;
        q.dest_pos = sec_to_frames(sec_[(size_t)dest].start);
        q.pre = jpre;
        q.post = jpost;
        return q;
    };

    if (finale_mode_) {
        if (cur_ < finale_) {
            if (s.hold) return natural(finale_);
            if (cur_ + 1 == finale_ && contiguous(cur_, finale_) && E - L <= sec_to_frames(tp_.finale_wait)) {
                return natural(finale_);
            }
            return urgent(finale_, Kind::Finale);
        }
        if (!last) return natural(cur_ + 1);
        return end_plan();
    }

    const int tgt = std::clamp(target_, 0, n - 1);
    if (tgt > cur_) {
        const int dest = tp_.skip ? tgt : cur_ + 1;
        if (s.hold) return natural(dest); // plays to its end, then goes straight to the target
        if (urgent_target_ || E - L > max_wait) return urgent(dest, Kind::Jump);
        return natural(dest);
    }

    const int64_t LS = sec_to_frames(s.loop_start);
    if (s.loop && E - LS > loop_pre + loop_post + sec_to_frames(0.25)) {
        p.kind = Kind::Loop;
        p.boundary = E;
        p.dest = cur_;
        p.dest_pos = LS;
        p.pre = loop_pre;
        p.post = loop_post;
        return p;
    }
    if (!last) return natural(cur_ + 1);
    return end_plan();
}

void MusicEngine::commit(const Plan& p) {
    Voice& lv = voices_[(size_t)lead_];
    const int64_t L = lv.pos;
    const int from = cur_;
    urgent_dest_ = -1;
    if (p.kind != Kind::Loop && p.dest >= target_) urgent_target_ = false;

    switch (p.kind) {
    case Kind::Continue:
        cur_ = p.dest;
        note_transition(Kind::Continue, from, cur_, p.boundary);
        return;
    case Kind::End:
        fade_all(std::max<int64_t>(kMinFade, p.post));
        ending_ = true;
        note_transition(Kind::End, from, -1, p.boundary);
        return;
    case Kind::Loop:
    case Kind::Jump:
    case Kind::Finale: {
        const int64_t overshoot = std::max<int64_t>(0, L - p.boundary);
        const int64_t pre = std::clamp<int64_t>(p.boundary - L, 0, p.pre);
        const int64_t len = std::max<int64_t>(kMinFade, pre + p.post);
        fade_all(len);
        const int vi = alloc_voice();
        Voice& nv = voices_[(size_t)vi];
        nv = Voice{};
        nv.active = true;
        nv.pos = p.dest_pos - pre + overshoot; // negative frames read as silence
        start_fade(nv, 1.0f, len, true);
        lead_ = vi;
        cur_ = p.dest;
        note_transition(p.kind, from, cur_, p.boundary);
        return;
    }
    default:
        return;
    }
}

int MusicEngine::alloc_voice() {
    for (size_t i = 0; i < voices_.size(); ++i) {
        if (!voices_[i].active) return (int)i;
    }
    // steal the quietest non-lead voice
    int best = -1;
    for (size_t i = 0; i < voices_.size(); ++i) {
        if ((int)i == lead_) continue;
        if (best < 0 || voices_[i].gain < voices_[(size_t)best].gain) best = (int)i;
    }
    if (best < 0) best = 0;
    voices_[(size_t)best].active = false;
    return best;
}

void MusicEngine::start_fade(Voice& v, float to, int64_t len, bool fade_in) {
    v.from = v.gain;
    v.to = to;
    v.fade_pos = 0;
    v.fade_len = std::max<int64_t>(1, len);
    v.fade_in = fade_in;
}

void MusicEngine::fade_all(int64_t len) {
    for (auto& v : voices_) {
        if (!v.active) continue;
        // a voice already fading out faster keeps its own (shorter) fade
        if (v.fade_len > 0 && v.to == 0.0f && (v.fade_len - v.fade_pos) <= len) continue;
        start_fade(v, 0.0f, len, false);
    }
}

void MusicEngine::note_transition(Kind k, int from, int to, int64_t boundary) {
    TransitionInfo info{};
    {
        std::lock_guard<std::mutex> lk(trans_mtx_);
        last_.kind = (int)k;
        last_.from = from;
        last_.to = to;
        last_.at = sr_ ? (double)boundary / (double)sr_ : 0.0;
        last_.serial++;
        info = last_;
    }
    if (transition_cb_) transition_cb_(transition_user_, info, out_frame_);
}

void MusicEngine::publish() {
    pos_pub_.store(lead_ >= 0 ? voices_[(size_t)lead_].pos : 0);
    cur_pub_.store(cur_);
    target_pub_.store(target_);
    playing_pub_.store(playing_);
    finale_pub_.store(finale_mode_);
}

bool MusicEngine::window_focused() {
#ifdef _WIN32
    HWND fg = GetForegroundWindow();
    if (fg == nullptr) return false;
    DWORD pid = 0;
    GetWindowThreadProcessId(fg, &pid);
    return pid == GetCurrentProcessId();
#else
    return true;
#endif
}

// ---------------------------------------------------------------------------
// MusicEngine: rendering
// ---------------------------------------------------------------------------

void MusicEngine::render(float* out, uint32_t frames) {
    std::fill(out, out + (size_t)frames * 2, 0.0f);
    drain_commands();

    PcmStore* pcm = pcm_.get();
    if (pcm == nullptr) {
        publish();
        return;
    }

    if (use_device_) {
        focus_check_countdown_ -= frames;
        if (focus_check_countdown_ <= 0) {
            focus_check_countdown_ = sr_ / 5;
            focused_ = window_focused();
        }
    }
    const bool hold = paused_ || (mute_unfocused_ && !focused_);
    if (hold && duck_ <= 0.0f) {
        publish();
        return; // fully paused: keep positions, output silence
    }

    const int64_t decoded = pcm->decoded();
    const int64_t base_out = out_frame_;
    uint32_t done = 0;
    int guard = 0;

    while (done < frames) {
        int64_t n = (int64_t)(frames - done);
        out_frame_ = base_out + done;

        if (playing_ && lead_ >= 0 && !preview_ && !ending_ && guard < 16) {
            const Plan p = compute_plan();
            if (p.kind != Kind::None) {
                const int64_t L = voices_[(size_t)lead_].pos;
                const int64_t D = p.boundary - p.pre;
                if (D <= L) {
                    commit(p);
                    ++guard;
                    continue;
                }
                n = std::min<int64_t>(n, D - L);
            }
        }
        if (preview_ && preview_end_ >= 0 && lead_ >= 0 && !ending_) {
            const int64_t L = voices_[(size_t)lead_].pos;
            if (L >= preview_end_) {
                fade_all(sec_to_frames(0.3));
                ending_ = true;
                note_transition(Kind::Stop, cur_, -1, L);
            } else {
                n = std::min<int64_t>(n, preview_end_ - L);
            }
        }

        float* o = out + (size_t)done * 2;
        for (auto& v : voices_) {
            if (!v.active) continue;
            for (int64_t i = 0; i < n; ++i) {
                if (v.fade_len > 0) {
                    const double t = (double)v.fade_pos / (double)v.fade_len;
                    if (v.to >= v.from) {
                        v.gain = v.from + (v.to - v.from) * (float)std::sin(t * kPi * 0.5);
                    } else {
                        v.gain = v.to + (v.from - v.to) * (float)std::cos(t * kPi * 0.5);
                    }
                    if (++v.fade_pos >= v.fade_len) {
                        v.gain = v.to;
                        v.fade_len = 0;
                        if (v.to <= 0.0f) {
                            v.active = false;
                            v.pos += 1;
                            break;
                        }
                    }
                }
                float l, r;
                pcm->read(v.pos, decoded, l, r);
                o[i * 2] += l * v.gain;
                o[i * 2 + 1] += r * v.gain;
                v.pos += 1;
            }
        }
        done += (uint32_t)n;
    }
    out_frame_ = base_out + frames;

    // voices finished?
    bool any = false;
    for (auto& v : voices_) any = any || v.active;
    if (!any && playing_) {
        playing_ = false;
        ending_ = false;
        preview_ = false;
        finale_mode_ = false;
    }

    // master volume + pause/focus duck
    const float duck_target = hold ? 0.0f : 1.0f;
    const float duck_step = 1.0f / (0.15f * (float)sr_);
    const float master_k = 1.0f / (0.05f * (float)sr_);
    for (uint32_t i = 0; i < frames; ++i) {
        if (duck_ < duck_target) duck_ = std::min(duck_target, duck_ + duck_step);
        else if (duck_ > duck_target) duck_ = std::max(duck_target, duck_ - duck_step);
        master_ += (master_target_ - master_) * master_k;
        const float g = master_ * duck_;
        out[i * 2] = std::clamp(out[i * 2] * g, -1.0f, 1.0f);
        out[i * 2 + 1] = std::clamp(out[i * 2 + 1] * g, -1.0f, 1.0f);
    }

    publish();
}

} // namespace btl
