// The game's own menu background (pc/sds/video/MenuBackground.bik, from the player's copy) for the iOS launcher,
// decoded with the same FFmpeg the game's Bink videos use (bink.cpp): frames as BGRA, looping. Without FFmpeg the
// launcher keeps its drawn city.
#include <cstdint>
#include <cstdlib>
#include <cstring>
#ifdef MAFIA2RE_FFMPEG
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
}

namespace {
struct MenuVideo {
    AVFormatContext* fmt = nullptr;
    AVCodecContext* dec = nullptr;
    AVPacket* pkt = nullptr;
    AVFrame* frame = nullptr;
    int stream = -1;
};

void Close(MenuVideo* v) {
    if (!v) return;
    if (v->frame) av_frame_free(&v->frame);
    if (v->pkt) av_packet_free(&v->pkt);
    if (v->dec) avcodec_free_context(&v->dec);
    if (v->fmt) avformat_close_input(&v->fmt);
    delete v;
}

inline uint8_t Clamp(int x) { return uint8_t(x < 0 ? 0 : x > 255 ? 255 : x); }
}  // namespace

extern "C" {
void* m2_menu_video_open(const char* path, int* w, int* h, double* fps) {
    auto* v = new MenuVideo;
    if (avformat_open_input(&v->fmt, path, nullptr, nullptr) < 0 || avformat_find_stream_info(v->fmt, nullptr) < 0) { Close(v); return nullptr; }
    v->stream = av_find_best_stream(v->fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (v->stream < 0) { Close(v); return nullptr; }
    AVStream* st = v->fmt->streams[v->stream];
    const AVCodec* codec = avcodec_find_decoder(st->codecpar->codec_id);
    if (!codec) { Close(v); return nullptr; }
    v->dec = avcodec_alloc_context3(codec);
    if (!v->dec || avcodec_parameters_to_context(v->dec, st->codecpar) < 0 || avcodec_open2(v->dec, codec, nullptr) < 0) { Close(v); return nullptr; }
    v->pkt = av_packet_alloc();
    v->frame = av_frame_alloc();
    *w = v->dec->width;
    *h = v->dec->height;
    *fps = st->avg_frame_rate.den ? av_q2d(st->avg_frame_rate) : 30.0;
    if (!(*fps > 1 && *fps < 121)) *fps = 30.0;
    return v;
}

// The next frame into bgra (w*h*4 bytes, rows of `stride`); back to the start at the end. 1 on success.
int m2_menu_video_frame(void* handle, uint8_t* bgra, int stride) {
    auto* v = static_cast<MenuVideo*>(handle);
    if (!v) return 0;
    for (int guard = 0; guard < 4096; ++guard) {
        int r = avcodec_receive_frame(v->dec, v->frame);
        if (r == 0) break;
        if (r != AVERROR(EAGAIN)) {  // end: rewind
            av_seek_frame(v->fmt, v->stream, 0, AVSEEK_FLAG_BACKWARD);
            avcodec_flush_buffers(v->dec);
        }
        r = av_read_frame(v->fmt, v->pkt);
        if (r < 0) {
            avcodec_send_packet(v->dec, nullptr);
            if (avcodec_receive_frame(v->dec, v->frame) == 0) break;
            av_seek_frame(v->fmt, v->stream, 0, AVSEEK_FLAG_BACKWARD);
            avcodec_flush_buffers(v->dec);
            continue;
        }
        if (v->pkt->stream_index == v->stream) avcodec_send_packet(v->dec, v->pkt);
        av_packet_unref(v->pkt);
        if (guard == 4095) return 0;
    }
    AVFrame* f = v->frame;
    if (f->format != AV_PIX_FMT_YUV420P && f->format != AV_PIX_FMT_YUVA420P) return 0;
    const int w = f->width, h = f->height;
    for (int y = 0; y < h; ++y) {  // BT.601, limited range
        const uint8_t* Y = f->data[0] + y * f->linesize[0];
        const uint8_t* U = f->data[1] + (y / 2) * f->linesize[1];
        const uint8_t* V = f->data[2] + (y / 2) * f->linesize[2];
        uint8_t* o = bgra + y * stride;
        for (int x = 0; x < w; ++x) {
            const int c = (Y[x] - 16) * 298, d = U[x / 2] - 128, e = V[x / 2] - 128;
            o[4 * x + 0] = Clamp((c + 516 * d + 128) >> 8);
            o[4 * x + 1] = Clamp((c - 100 * d - 208 * e + 128) >> 8);
            o[4 * x + 2] = Clamp((c + 409 * e + 128) >> 8);
            o[4 * x + 3] = 255;
        }
    }
    av_frame_unref(f);
    return 1;
}

void m2_menu_video_close(void* handle) { Close(static_cast<MenuVideo*>(handle)); }
}
#else
extern "C" {
void* m2_menu_video_open(const char*, int*, int*, double*) { return nullptr; }
int m2_menu_video_frame(void*, uint8_t*, int) { return 0; }
void m2_menu_video_close(void*) {}
}
#endif
