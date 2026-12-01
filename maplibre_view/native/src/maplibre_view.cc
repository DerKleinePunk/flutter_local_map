// MapLibre Native as an ivi-homescreen platform view (ihs_shared,
// ihs/platform_view.h), built like video_grabber's grabber_view.cc.
//
// Each view owns a thread with its own GMainContext. On it lives a MapLibre
// runtime and map (GObject binding of maplibre-native-ffi, which delivers its
// callbacks on the thread-default main context of the calling thread). The map
// renders in CONTINUOUS mode into a ring of dma-bufs that MapLibre allocates
// itself (EGL, ARGB8888 linear); every finished frame goes to the shell with
// ihs_pv_submit, which scans it out on a KMS plane or draws it as a texture.
//
// Dart loads the library, calls mlv_register() and drives the camera with the
// mlv_* functions below. All of them only post work to the view's thread.

#include <gbm.h>
#include <glib.h>
#include <poll.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#include <maplibre-native-ffi.h>

#include "ihs/platform_view.h"

namespace mlv {
namespace {

constexpr const char* kViewType = "local_map/maplibre";
constexpr uint32_t kRingSize = 4;
constexpr size_t kMaxHeld = 2;  // frames the shell may still be reading
constexpr int kMinFrameMs = 15;  // ~60 fps cap for demands
constexpr uint32_t kFourccArgb8888 = 0x34325241;  // 'AR24'
constexpr uint32_t kFourccXrgb8888 = 0x34325258;  // 'XR24'
constexpr uint64_t kModLinear = 0;

uint64_t NowNs() {
  return static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch())
          .count());
}

struct Config {
  std::string style;  // URL, e.g. file:///home/pi/maplibre-probe/nav.json
  double lat = 50.1109;
  double lon = 8.6821;
  double zoom = 14;
};

// creationParams: UTF-8 text, one key=value per line.
Config ParseConfig(const uint8_t* data, size_t size) {
  Config c;
  std::string text(reinterpret_cast<const char*>(data), data ? size : 0);
  size_t pos = 0;
  while (pos < text.size()) {
    size_t end = text.find('\n', pos);
    if (end == std::string::npos) end = text.size();
    const std::string line = text.substr(pos, end - pos);
    pos = end + 1;
    const size_t eq = line.find('=');
    if (eq == std::string::npos) continue;
    const std::string k = line.substr(0, eq);
    const std::string v = line.substr(eq + 1);
    if (k == "style") c.style = v;
    else if (k == "lat") c.lat = std::atof(v.c_str());
    else if (k == "lon") c.lon = std::atof(v.c_str());
    else if (k == "zoom") c.zoom = std::atof(v.c_str());
  }
  if (const char* s = std::getenv("MLV_STYLE")) {  // NOLINT(concurrency-mt-unsafe)
    c.style = s;
  }
  return c;
}

struct Stats {
  std::atomic<uint64_t> demanded{0};
  std::atomic<uint64_t> submitted{0};
  std::atomic<uint64_t> presented{0};
  std::atomic<uint64_t> submit_errors{0};
};

void LogError(int32_t id, const char* what, GError* err) {
  std::fprintf(stderr, "[maplibre_view] view %d: %s: %s\n", id, what,
               err ? err->message : "?");
  if (err) g_error_free(err);
}

class MapView {
 public:
  MapView(int32_t id, IhsPlatformView* view, uint32_t width, uint32_t height,
          Config config)
      : id_(id), view_(view), width_(width), height_(height),
        config_(std::move(config)) {}

  ~MapView() { Stop(); }

  void Start() {
    thread_ = std::thread([this] { Run(); });
    std::unique_lock<std::mutex> lock(ready_mutex_);
    ready_cv_wait(lock);
  }

  void Stop() {
    if (!thread_.joinable()) return;
    Post([this] { Teardown(); });
    thread_.join();
  }

  // Runs @fn on the view's thread.
  void Post(std::function<void()> fn) {
    auto* f = new std::function<void()>(std::move(fn));
    g_main_context_invoke_full(
        ctx_, G_PRIORITY_DEFAULT,
        [](gpointer data) -> gboolean {
          (*static_cast<std::function<void()>*>(data))();
          return G_SOURCE_REMOVE;
        },
        f, [](gpointer data) { delete static_cast<std::function<void()>*>(data); });
  }

  void SetSuspended(bool s) { suspended_.store(s); }
  void OnPresented() { stats_.presented.fetch_add(1); }
  Stats& stats() { return stats_; }
  int32_t id() const { return id_; }

  // --- camera, on the view's thread -------------------------------------
  void Camera(double lat, double lon, double zoom, double bearing,
              double pitch, double duration_ms) {
    if (!map_) return;
    MaplibreNativeFfiCameraOptions* cam = maplibre_native_ffi_camera_options_new();
    MaplibreNativeFfiLatLng ll{lat, lon};
    maplibre_native_ffi_camera_options_set_center(cam, &ll);
    if (zoom >= 0) maplibre_native_ffi_camera_options_set_zoom(cam, zoom);
    if (!std::isnan(bearing)) maplibre_native_ffi_camera_options_set_bearing(cam, bearing);
    if (!std::isnan(pitch)) maplibre_native_ffi_camera_options_set_pitch(cam, pitch);
    MaplibreNativeFfiCameraUpdate* upd = maplibre_native_ffi_camera_update_new();
    maplibre_native_ffi_camera_update_set_camera(upd, cam);
    if (duration_ms > 0) {
      MaplibreNativeFfiAnimationOptions* anim = maplibre_native_ffi_animation_options_new();
      maplibre_native_ffi_animation_options_set_duration_ms(anim, duration_ms);
      maplibre_native_ffi_camera_update_set_animation(upd, anim);
      maplibre_native_ffi_camera_update_set_mode(upd, MAPLIBRE_NATIVE_FFI_CAMERA_UPDATE_MODE_EASE);
      g_object_unref(anim);
    } else {
      maplibre_native_ffi_camera_update_set_mode(upd, MAPLIBRE_NATIVE_FFI_CAMERA_UPDATE_MODE_JUMP);
    }
    maplibre_native_ffi_map_update_camera_async(map_, upd, nullptr, nullptr);
    g_object_unref(upd);
    g_object_unref(cam);
  }

  // Pan by (dx, dy) screen pixels, and/or scale around (ax, ay).
  void Gesture(int phase, double dx, double dy, double scale, double ax,
               double ay) {
    if (!map_) return;
    MaplibreNativeFfiCameraDelta* d = maplibre_native_ffi_camera_delta_new();
    if (dx != 0 || dy != 0) {
      MaplibreNativeFfiScreenPoint off{dx, dy};
      maplibre_native_ffi_camera_delta_set_offset(d, &off);
    }
    if (scale > 0 && scale != 1.0) {
      maplibre_native_ffi_camera_delta_set_scale(d, scale);
      MaplibreNativeFfiScreenPoint anchor{ax, ay};
      maplibre_native_ffi_camera_delta_set_anchor(d, &anchor);
    }
    maplibre_native_ffi_camera_delta_set_gesture_phase(
        d, static_cast<MaplibreNativeFfiGesturePhase>(phase));
    maplibre_native_ffi_map_apply_camera_delta_async(map_, d, nullptr, nullptr);
    g_object_unref(d);
  }

 private:
  void ready_cv_wait(std::unique_lock<std::mutex>& lock) {
    ready_cv_.wait(lock, [this] { return ctx_ready_; });
  }

  void Run() {
    ctx_ = g_main_context_new();
    g_main_context_push_thread_default(ctx_);
    loop_ = g_main_loop_new(ctx_, FALSE);
    {
      std::scoped_lock const lock(ready_mutex_);
      ctx_ready_ = true;
    }
    ready_cv_.notify_all();
    Setup();
    g_main_loop_run(loop_);
    g_main_loop_unref(loop_);
    g_main_context_pop_thread_default(ctx_);
    // Let pending callbacks of released handles run out.
    while (g_main_context_iteration(ctx_, FALSE)) {
    }
    g_main_context_unref(ctx_);
  }

  void Setup() {
    GError* err = nullptr;
    MaplibreNativeFfiRuntimeOptions* ropts = maplibre_native_ffi_runtime_options_new();
    runtime_ = maplibre_native_ffi_runtime_create(ropts, &err);
    g_object_unref(ropts);
    if (!runtime_) return LogError(id_, "runtime", err);

    MaplibreNativeFfiMapOptions* mopts = maplibre_native_ffi_map_options_new();
    MaplibreNativeFfiLogicalExtent ext{width_, height_, 1.0};
    maplibre_native_ffi_map_options_set_initial_extent(mopts, &ext);
    maplibre_native_ffi_map_options_set_map_mode(mopts, MAPLIBRE_NATIVE_FFI_MAP_MODE_CONTINUOUS);
    map_ = maplibre_native_ffi_runtime_create_map(runtime_, mopts, &err);
    g_object_unref(mopts);
    if (!map_) return LogError(id_, "map", err);

    MaplibreNativeFfiDmaBufRingDescriptor* ring = maplibre_native_ffi_dma_buf_ring_descriptor_new();
    MaplibreNativeFfiLogicalSize size{width_, height_};
    maplibre_native_ffi_dma_buf_ring_descriptor_set_logical_size(ring, &size);
    maplibre_native_ffi_dma_buf_ring_descriptor_set_buffer_count(ring, kRingSize);
    const MaplibreNativeFfiDmaBufFormat formats[] = {
        {kFourccArgb8888, kModLinear}, {kFourccXrgb8888, kModLinear}};
    maplibre_native_ffi_dma_buf_ring_descriptor_set_formats(ring, formats, 2);

    redraw_wake_ = maplibre_native_ffi_wake_new();
    maplibre_native_ffi_wake_set_callback(
        redraw_wake_, [](gpointer self) { static_cast<MapView*>(self)->OnRedraw(); },
        this, nullptr);
    frame_wake_ = maplibre_native_ffi_wake_new();
    maplibre_native_ffi_wake_set_callback(
        frame_wake_, [](gpointer self) { static_cast<MapView*>(self)->OnFrame(); },
        this, nullptr);
    MaplibreNativeFfiRenderSessionAttachOptions* aopts =
        maplibre_native_ffi_render_session_attach_options_new();
    maplibre_native_ffi_render_session_attach_options_set_driver(
        aopts, MAPLIBRE_NATIVE_FFI_RENDER_DRIVER_CORE_WORKER);
    maplibre_native_ffi_render_session_attach_options_set_redraw_wake(aopts, redraw_wake_);
    maplibre_native_ffi_render_session_attach_options_set_frame_wake(aopts, frame_wake_);
    session_ = maplibre_native_ffi_map_attach_dma_buf_ring(map_, ring, nullptr, aopts, &err);
    g_object_unref(aopts);
    g_object_unref(ring);
    if (!session_) return LogError(id_, "attach dma-buf ring", err);

    if (!config_.style.empty()) {
      maplibre_native_ffi_map_set_style_url_async(map_, config_.style.c_str(), nullptr, nullptr);
    }
    Camera(config_.lat, config_.lon, config_.zoom, NAN, NAN, 0);
    std::fprintf(stderr, "[maplibre_view] view %d: %ux%u, style %s\n", id_,
                 width_, height_, config_.style.c_str());
  }

  void OnRedraw() {
    if (!session_ || suspended_.load()) return;
    const uint64_t now = NowNs();
    const uint64_t since_ms = (now - last_demand_ns_) / 1000000;
    if (since_ms < static_cast<uint64_t>(kMinFrameMs)) {
      if (pacing_source_ == nullptr) {
        pacing_source_ = g_timeout_source_new(static_cast<guint>(kMinFrameMs - since_ms));
        g_source_set_callback(
            pacing_source_,
            [](gpointer self) -> gboolean {
              auto* v = static_cast<MapView*>(self);
              g_source_unref(v->pacing_source_);
              v->pacing_source_ = nullptr;
              v->Demand();
              return G_SOURCE_REMOVE;
            },
            this, nullptr);
        g_source_attach(pacing_source_, ctx_);
      }
      return;
    }
    Demand();
  }

  void Demand() {
    if (!session_) return;
    last_demand_ns_ = NowNs();
    MaplibreNativeFfiFrameDemand demand{static_cast<MaplibreNativeFfiFrameDemandFlag>(0),
                                        ++token_};
    GError* err = nullptr;
    if (!maplibre_native_ffi_render_session_demand_frame(session_, &demand, &err)) {
      LogError(id_, "demand", err);
      return;
    }
    stats_.demanded.fetch_add(1);
  }

  void OnFrame() {
    if (!session_) return;
    GError* err = nullptr;
    if (GPtrArray* results = maplibre_native_ffi_render_session_drain_frame_results(session_, &err)) {
      g_ptr_array_unref(results);
    } else if (err) {
      g_error_free(err);
      err = nullptr;
    }
    MaplibreNativeFfiAcquiredFrame* frame =
        maplibre_native_ffi_render_session_acquire_frame(session_, &err);
    if (frame == nullptr) {
      if (err) LogError(id_, "acquire", err);
      return;
    }
    Submit(frame);
  }

  void Submit(MaplibreNativeFfiAcquiredFrame* frame) {
    GError* err = nullptr;
    MaplibreNativeFfiDmaBufFrame* buf = maplibre_native_ffi_acquired_frame_get_dma_buf(frame, &err);
    if (buf == nullptr) {
      LogError(id_, "get dma-buf", err);
      ReleaseFrame(frame);
      return;
    }
    GPtrArray* planes = maplibre_native_ffi_dma_buf_frame_get_planes(buf);
    IhsFrame f{};
    f.struct_size = sizeof(f);
    f.format.fourcc = maplibre_native_ffi_dma_buf_frame_get_fourcc(buf);
    f.format.modifier = maplibre_native_ffi_dma_buf_frame_get_modifier(buf);
    f.width = maplibre_native_ffi_dma_buf_frame_get_width(buf);
    f.height = maplibre_native_ffi_dma_buf_frame_get_height(buf);
    f.buffer_id = maplibre_native_ffi_dma_buf_frame_get_slot(buf);
    f.plane_count = planes ? std::min<uint32_t>(planes->len, 4) : 0;
    bool ok = f.plane_count > 0;
    for (uint32_t i = 0; i < f.plane_count; ++i) {
      auto* p = static_cast<MaplibreNativeFfiDmaBufPlane*>(g_ptr_array_index(planes, i));
      // The session owns the fds; ihs_pv_submit consumes what it gets.
      f.plane_fd[i] = ::dup(p->fd);
      f.plane_offset[i] = p->offset;
      f.plane_stride[i] = p->stride;
      ok = ok && f.plane_fd[i] >= 0;
    }
    // planes is borrowed from buf (transfer none), freed with it.
    maplibre_native_ffi_dma_buf_frame_free(buf);
    if (!ok) {
      for (uint32_t i = 0; i < f.plane_count; ++i)
        if (f.plane_fd[i] >= 0) ::close(f.plane_fd[i]);
      ReleaseFrame(frame);
      return;
    }
    if (!format_logged_) {
      format_logged_ = true;
      std::fprintf(stderr,
                   "[maplibre_view] view %d: frame %ux%u fourcc %#x mod %#llx "
                   "planes %u stride %u\n",
                   id_, f.width, f.height, f.format.fourcc,
                   static_cast<unsigned long long>(f.format.modifier),
                   f.plane_count, f.plane_stride[0]);
    }
    int release = -1;
    const int rc = ihs_pv_submit(view_, &f, -1, &release);
    if (rc != IHS_PV_OK) {
      if (stats_.submit_errors.fetch_add(1) == 0) {
        std::fprintf(stderr, "[maplibre_view] view %d: submit failed %d\n", id_, rc);
      }
      if (release >= 0) ::close(release);
      ReleaseFrame(frame);
      return;
    }
    stats_.submitted.fetch_add(1);
    held_.push_back({frame, release});
    while (held_.size() > kMaxHeld) {
      Held h = held_.front();
      held_.pop_front();
      if (h.release_fd >= 0) {
        pollfd p{h.release_fd, POLLIN, 0};
        ::poll(&p, 1, 50);
        ::close(h.release_fd);
      }
      ReleaseFrame(h.frame);
    }
  }

  static void ReleaseFrame(MaplibreNativeFfiAcquiredFrame* frame) {
    MaplibreNativeFfiGpuSync sync{MAPLIBRE_NATIVE_FFI_GPU_SYNC_CPU_COMPLETE, 0, 0};
    GError* err = nullptr;
    if (!maplibre_native_ffi_acquired_frame_release(frame, &sync, &err) && err) {
      g_error_free(err);
    }
    g_object_unref(frame);
  }

  void Teardown() {
    if (pacing_source_) {
      g_source_destroy(pacing_source_);
      g_source_unref(pacing_source_);
      pacing_source_ = nullptr;
    }
    for (Held& h : held_) {
      if (h.release_fd >= 0) {
        pollfd p{h.release_fd, POLLIN, 0};
        ::poll(&p, 1, 100);
        ::close(h.release_fd);
      }
      ReleaseFrame(h.frame);
    }
    held_.clear();
    // Dropping the last reference disposes each handle; the session first,
    // since it keeps the map, and the map keeps the runtime.
    if (session_) { g_object_unref(session_); session_ = nullptr; }
    if (map_) { g_object_unref(map_); map_ = nullptr; }
    if (runtime_) { g_object_unref(runtime_); runtime_ = nullptr; }
    if (redraw_wake_) { g_object_unref(redraw_wake_); redraw_wake_ = nullptr; }
    if (frame_wake_) { g_object_unref(frame_wake_); frame_wake_ = nullptr; }
    g_main_loop_quit(loop_);
  }

  struct Held {
    MaplibreNativeFfiAcquiredFrame* frame;
    int release_fd;
  };

  const int32_t id_;
  IhsPlatformView* const view_;
  const uint32_t width_;
  const uint32_t height_;
  const Config config_;
  std::thread thread_;
  std::mutex ready_mutex_;
  std::condition_variable ready_cv_;
  bool ctx_ready_ = false;
  GMainContext* ctx_ = nullptr;
  GMainLoop* loop_ = nullptr;
  MaplibreNativeFfiRuntime* runtime_ = nullptr;
  MaplibreNativeFfiMap* map_ = nullptr;
  MaplibreNativeFfiRenderSession* session_ = nullptr;
  MaplibreNativeFfiWake* redraw_wake_ = nullptr;
  MaplibreNativeFfiWake* frame_wake_ = nullptr;
  GSource* pacing_source_ = nullptr;
  uint64_t last_demand_ns_ = 0;
  uint64_t token_ = 0;
  std::deque<Held> held_;
  std::atomic<bool> suspended_{false};
  bool format_logged_ = false;
  Stats stats_;
};

std::mutex g_views_mutex;
std::map<int32_t, MapView*> g_views;

template <typename Fn>
int WithView(int32_t id, Fn&& fn) {
  std::scoped_lock const lock(g_views_mutex);
  const auto it = g_views.find(id);
  if (it == g_views.end()) return -1;
  fn(it->second);
  return 0;
}

void OnDispose(void* user_data) {
  auto* v = static_cast<MapView*>(user_data);
  {
    std::scoped_lock const lock(g_views_mutex);
    g_views.erase(v->id());
  }
  delete v;  // Stop() joins the thread
}

void OnSuspended(void* user_data, uint8_t suspended) {
  static_cast<MapView*>(user_data)->SetSuspended(suspended != 0);
}

void OnPresented(void* user_data, uint64_t, uint64_t, uint32_t, uint64_t, uint32_t) {
  static_cast<MapView*>(user_data)->OnPresented();
}

int Factory(const IhsPvCreateInfo* info, void* /*factory_user_data*/,
            IhsPlatformView* view, IhsPvCallbacks* out_callbacks,
            void** out_user_data) {
  IhsEglContext egl{};
  egl.struct_size = sizeof(egl);
  if (ihs_pv_egl_context(&egl) != IHS_PV_OK || egl.gbm_device == nullptr) {
    std::fprintf(stderr,
                 "[maplibre_view] need the drm-kms-egl backend (gbm device)\n");
    return IHS_PV_ERR_UNSUPPORTED;
  }
  static const IhsFormatModifier kFormats[] = {
      {kFourccArgb8888, 0, kModLinear}, {kFourccXrgb8888, 0, kModLinear}};
  IhsPvRequirements req{};
  req.struct_size = sizeof(req);
  req.kinds = IHS_PV_KIND_TEXTURE_DMABUF_IMPORT | IHS_PV_KIND_DRM_PLANE;
  req.formats = kFormats;
  req.format_count = 2;
  req.needs_alpha = 0;
  req.sync = IHS_PV_SYNC_IMPLICIT;
  req.z_order = IHS_PV_Z_INLINE;
  IhsPvGrant grant{};
  grant.struct_size = sizeof(grant);
  const int rc = ihs_pv_negotiate(view, &req, &grant);
  std::fprintf(stderr,
               "[maplibre_view] view %d %.0fx%.0f: negotiate %d kind %u "
               "fourcc %#x\n",
               info->id, info->width, info->height, rc, grant.granted_kind,
               grant.format.fourcc);
  if (rc != IHS_PV_OK || grant.granted_kind == IHS_PV_KIND_SOFTWARE_SHM) {
    return IHS_PV_ERR_UNSUPPORTED;
  }
  const auto w = static_cast<uint32_t>(info->width > 1 ? info->width : 1024);
  const auto h = static_cast<uint32_t>(info->height > 1 ? info->height : 600);
  auto* v = new MapView(info->id, view, w, h,
                        ParseConfig(info->params, info->params_size));
  out_callbacks->struct_size = sizeof(*out_callbacks);
  out_callbacks->dispose = &OnDispose;
  out_callbacks->set_suspended = &OnSuspended;
  out_callbacks->presented = &OnPresented;
  *out_user_data = v;
  {
    std::scoped_lock const lock(g_views_mutex);
    g_views[info->id] = v;
  }
  v->Start();
  return IHS_PV_OK;
}

}  // namespace
}  // namespace mlv

extern "C" {

// Registers the view type, on the platform thread (posted if needed).
__attribute__((visibility("default"))) int mlv_register() {
  auto do_register = [](void*) {
    const int rc = ihs_pv_register_factory(mlv::kViewType, &mlv::Factory, nullptr);
    std::fprintf(stderr, "[maplibre_view] register %s: %d\n", mlv::kViewType, rc);
  };
  if (ihs_pv_is_platform_thread != nullptr && ihs_pv_post_platform_task != nullptr &&
      ihs_pv_is_platform_thread() == 0) {
    return ihs_pv_post_platform_task(do_register, nullptr);
  }
  do_register(nullptr);
  return IHS_PV_OK;
}

// Camera: zoom < 0, bearing/pitch NaN = keep. duration_ms 0 = jump.
__attribute__((visibility("default"))) int mlv_camera(int32_t id, double lat, double lon,
                                                      double zoom, double bearing,
                                                      double pitch, double duration_ms) {
  return mlv::WithView(id, [=](mlv::MapView* v) {
    v->Post([=] { v->Camera(lat, lon, zoom, bearing, pitch, duration_ms); });
  });
}

// Gesture: phase 1 begin, 2 update, 3 end; pan (dx, dy) in view pixels,
// scale (1 = none) around (ax, ay).
__attribute__((visibility("default"))) int mlv_gesture(int32_t id, int32_t phase, double dx,
                                                       double dy, double scale, double ax,
                                                       double ay) {
  return mlv::WithView(id, [=](mlv::MapView* v) {
    v->Post([=] { v->Gesture(phase, dx, dy, scale, ax, ay); });
  });
}

// Counters: out[0] demanded, out[1] submitted, out[2] presented,
// out[3] submit errors. -1 if the view does not exist.
__attribute__((visibility("default"))) int mlv_stats(int32_t id, uint64_t* out) {
  return mlv::WithView(id, [=](mlv::MapView* v) {
    out[0] = v->stats().demanded.load();
    out[1] = v->stats().submitted.load();
    out[2] = v->stats().presented.load();
    out[3] = v->stats().submit_errors.load();
  });
}

}  // extern "C"
