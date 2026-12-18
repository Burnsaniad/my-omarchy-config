#define WLR_USE_UNSTABLE

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

extern "C" {
#include <lua.h>
#include <linux/input-event-codes.h>
}

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/config/values/types/BoolValue.hpp>
#include <hyprland/src/config/values/types/FloatValue.hpp>
#include <hyprland/src/devices/IPointer.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/helpers/math/Math.hpp>
#include <hyprland/src/input/Keys.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/managers/SeatManager.hpp>
#include <hyprland/src/managers/SessionLockManager.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/output/MonitorZoomController.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/pointer/PointerManager.hpp>
#include <hyprland/src/pointer/cursor/CursorShapeOverrideController.hpp>
#include <hyprland/src/render/Context.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/state/MonitorState.hpp>

inline HANDLE PHANDLE = nullptr;

namespace {

enum class eDragState : uint8_t {
    IDLE = 0,
    PANNING,
};

struct SMonitorCam {
    CBox     cam{};
    Vector2D lastMonSize{};
    float    lastZoom    = 1.0f;
    bool     initialized = false;
};

struct SMonitorDpmsListener {
    MONITORID           id = MONITOR_INVALID;
    CHyprSignalListener dpmsChanged;
};

struct SPluginState {
    // Config values (registered via HyprlandAPI::addConfigValueV2)
    SP<Config::Values::CFloatValue> stepFactor;
    SP<Config::Values::CFloatValue> maxZoom;
    SP<Config::Values::CFloatValue> snapThreshold;
    SP<Config::Values::CFloatValue> panSpeed;
    SP<Config::Values::CBoolValue>  enabled;

    // Function hooks
    CFunctionHook* hookZoomWithDetachedCamera = nullptr;
    CFunctionHook* hookOnMouseMoved           = nullptr;

    // Event listeners
    std::vector<CHyprSignalListener>  listeners;
    std::vector<SMonitorDpmsListener> dpmsListeners;

    // Registered IPC command
    SP<IPC::Socket1::SCommand> ipcCommand;

    // Zoom state
    double                             targetZoom         = 1.0;
    double                             lastSyncedExternal = 1.0;
    bool                               applyingZoom       = false;
    bool                               inReset            = false;
    bool                               configSeen         = false;
    int64_t                            lastSuspendOffsetS = 0;
    bool                               hasSuspendBaseline = false;
    std::unordered_map<MONITORID, SMonitorCam> monCams;
    MONITORID                          lastPointerMon     = MONITOR_INVALID;

    // Drag / Pan state
    eDragState    dragState              = eDragState::IDLE;
    bool          swallowNextLeftRelease = false;
    PHLMONITORREF panMonitor;
    double        edgeBarrierAccumX      = 0.0;
    double        edgeBarrierAccumY      = 0.0;
};

std::unique_ptr<SPluginState> g_state;

// Helpers --------------------------------------------------------------------

bool isSessionLockedSafe() {
    return g_pSessionLockManager &&
           (g_pSessionLockManager->isSessionLocked() ||
            g_pSessionLockManager->anySessionLockSurfacesPresent());
}

bool isPointerLockedSafe() {
    return g_pInputManager && g_pInputManager->isLocked();
}

bool hasSuperShiftExact() {
    if (!g_pInputManager)
        return false;
    const auto mods = g_pInputManager->getModsFromAllKBs();
    constexpr auto want = Input::HL_MODIFIER_META | Input::HL_MODIFIER_SHIFT;
    constexpr auto mask = Input::HL_MODIFIER_META | Input::HL_MODIFIER_SHIFT |
                          Input::HL_MODIFIER_CTRL | Input::HL_MODIFIER_ALT;
    return (mods & mask) == want;
}

bool hasSuperShiftHeld() {
    if (!g_pInputManager)
        return false;
    const auto mods = g_pInputManager->getModsFromAllKBs();
    constexpr auto want = Input::HL_MODIFIER_META | Input::HL_MODIFIER_SHIFT;
    return (mods & want) == want;
}

PHLMONITOR findMonitorAtPoint(const Vector2D& pt) {
    if (!State::monitorState())
        return nullptr;
    for (const auto& mon : State::monitorState()->monitors()) {
        if (!mon || !mon->m_enabled)
            continue;
        if (mon->logicalBox().containsPoint(pt))
            return mon;
    }
    return nullptr;
}

PHLMONITOR findMonitorAtCursor() {
    if (!Pointer::mgr())
        return nullptr;
    return findMonitorAtPoint(Pointer::mgr()->untransformedPosition());
}

PHLMONITOR findMonitorByZoomCtrl(const void* ctrlPtr) {
    if (!ctrlPtr || !State::monitorState())
        return nullptr;
    for (const auto& mon : State::monitorState()->monitors()) {
        if (!mon)
            continue;
        if (static_cast<const void*>(&mon->m_zoomController) == ctrlPtr)
            return mon;
    }
    return nullptr;
}

void damageAllMonitors() {
    if (!g_pHyprRenderer || !State::monitorState())
        return;
    for (const auto& mon : State::monitorState()->monitors()) {
        if (mon && mon->m_enabled)
            g_pHyprRenderer->damageMonitor(mon);
    }
}

struct SBoolGuard {
    bool& flag;
    explicit SBoolGuard(bool& f) : flag(f) { flag = true; }
    ~SBoolGuard() { flag = false; }
};

int64_t currentSuspendOffsetSec() {
    timespec boot{}, mono{};
    if (clock_gettime(CLOCK_BOOTTIME, &boot) != 0 || clock_gettime(CLOCK_MONOTONIC, &mono) != 0)
        return 0;
    return static_cast<int64_t>(boot.tv_sec - mono.tv_sec);
}

void endDrag(bool swallowReleaseIfActive);

bool isPluginEnabled() {
    if (!g_state)
        return false;
    if (g_state->configSeen && g_state->enabled)
        return g_state->enabled->value();
    return true;
}

double cfgStepFactor() {
    const float v = (g_state && g_state->stepFactor) ? g_state->stepFactor->value() : 0.0f;
    return std::clamp<double>(v > 0.01f ? v : 1.2f, 1.01, 3.0);
}

double cfgMaxZoom() {
    const float v = (g_state && g_state->maxZoom) ? g_state->maxZoom->value() : 0.0f;
    return std::clamp<double>(v > 0.01f ? v : 4.0f, 1.5, 10.0);
}

double cfgSnapThreshold() {
    const float v = (g_state && g_state->snapThreshold) ? g_state->snapThreshold->value() : 0.0f;
    return std::clamp<double>(v > 0.0001f ? v : 0.02f, 0.001, 0.2);
}

double cfgPanSpeed() {
    const float v = (g_state && g_state->panSpeed) ? g_state->panSpeed->value() : 0.0f;
    return std::clamp<double>(v > 0.01f ? v : 1.0f, 0.1, 5.0);
}

double clampZoom(double z) {
    const double maxZ  = cfgMaxZoom();
    const double snapT = cfgSnapThreshold();
    if (z <= 1.0 + snapT)
        return 1.0;
    if (z >= maxZ)
        return maxZ;
    return z;
}

void applyZoomFactorLua(double z) {
    if (!g_pCompositor || g_pCompositor->m_isShuttingDown || !IPC::Socket1::sock())
        return;
    char buf[128];
    if (z <= 1.0)
        std::snprintf(buf, sizeof(buf), "/eval hl.config({ cursor = { zoom_factor = 1 } })");
    else
        std::snprintf(buf, sizeof(buf), "/eval hl.config({ cursor = { zoom_factor = %.4f } })", z);
    IPC::Socket1::sock()->invoke(buf);
}

void setZoomFactor(double newZoom, bool forceKeyword = true) {
    if (!g_state || !g_pCompositor || g_pCompositor->m_isShuttingDown)
        return;

    newZoom = clampZoom(newZoom);
    if (std::abs(newZoom - g_state->targetZoom) < 1e-4 && !forceKeyword)
        return;

    g_state->targetZoom         = newZoom;
    g_state->lastSyncedExternal = newZoom;

    g_state->lastSuspendOffsetS = currentSuspendOffsetSec();
    g_state->hasSuspendBaseline = true;

    if (newZoom <= 1.0)
        g_state->monCams.clear();

    if (forceKeyword && !g_state->applyingZoom) {
        SBoolGuard guard(g_state->applyingZoom);
        applyZoomFactorLua(newZoom);
    }

    damageAllMonitors();
}

void clearCursorOverrideSafe() {
    if (Pointer::Cursor::overrideController)
        Pointer::Cursor::overrideController->unsetOverride(Pointer::Cursor::CURSOR_OVERRIDE_SPECIAL_ACTION);
}

void endDrag(bool swallowReleaseIfActive) {
    if (!g_state)
        return;

    if (g_state->dragState == eDragState::PANNING) {
        clearCursorOverrideSafe();
        if (swallowReleaseIfActive)
            g_state->swallowNextLeftRelease = true;
    }

    g_state->dragState = eDragState::IDLE;
    g_state->panMonitor.reset();
}

void checkSuspendOrSessionReset() {
    if (!g_state || g_state->targetZoom <= 1.0001)
        return;

    const int64_t off = currentSuspendOffsetSec();
    if (!g_state->hasSuspendBaseline) {
        g_state->lastSuspendOffsetS = off;
        g_state->hasSuspendBaseline = true;
    } else if (std::abs(off - g_state->lastSuspendOffsetS) >= 2) {
        g_state->lastSuspendOffsetS = off;
        endDrag(true);
        g_state->monCams.clear();
        g_state->targetZoom = 1.0;
        g_state->lastSyncedExternal = 1.0;
        if (g_pCompositor && !g_pCompositor->m_isShuttingDown && !g_state->applyingZoom) {
            SBoolGuard guard(g_state->applyingZoom);
            applyZoomFactorLua(1.0);
        }
        damageAllMonitors();
        return;
    }

    if (g_pCompositor && (!g_pCompositor->m_sessionActive || !g_pCompositor->m_dpmsStateOn)) {
        endDrag(true);
        g_state->monCams.clear();
        g_state->targetZoom = 1.0;
        g_state->lastSyncedExternal = 1.0;
        if (!g_pCompositor->m_isShuttingDown && !g_state->applyingZoom) {
            SBoolGuard guard(g_state->applyingZoom);
            applyZoomFactorLua(1.0);
        }
        damageAllMonitors();
    }
}

void restoreZoomStateDirect() {
    if (State::monitorState()) {
        for (const auto& mon : State::monitorState()->monitors()) {
            if (!mon)
                continue;
            mon->m_zoomController.clearAnchor();
            mon->m_zoomController.m_resetCameraState = true;
            if (mon->m_cursorZoom)
                mon->m_cursorZoom->setValueAndWarp(1.0f);
        }
    }
    damageAllMonitors();
}

void resetZoomAndDrag(bool invokeKeyword = true) {
    if (!g_state || g_state->inReset)
        return;

    g_state->inReset = true;
    endDrag(true);
    g_state->monCams.clear();

    if (g_state->targetZoom > 1.0 || invokeKeyword)
        setZoomFactor(1.0, invokeKeyword);

    g_state->inReset = false;
}

double effectiveZoomOnMonitor(const PHLMONITOR& mon) {
    if (!mon || !Pointer::mgr())
        return 1.0;

    const Vector2D ptr              = Pointer::mgr()->untransformedPosition();
    const bool     pointerOnMonitor = mon->logicalBox().containsPoint(ptr);
    const float    rawZoom          = mon->m_cursorZoom ? mon->m_cursorZoom->value() : 1.0f;
    const float    startup          = mon->m_zoomAnimProgress ? mon->m_zoomAnimProgress->value() : 1.0f;
    return static_cast<double>(Monitor::CMonitorZoomController::zoomFactor(rawZoom, startup, pointerOnMonitor));
}

// Keep targetZoom in sync if external Hyprland commands (e.g. SUPER+CTRL+Z or hyprctl keyword) changed cursor:zoom_factor
void syncExternalZoomIfChanged(const PHLMONITOR& mon) {
    if (!g_state || !mon || !mon->m_cursorZoom || g_state->applyingZoom)
        return;
    const Vector2D ptr = Pointer::mgr() ? Pointer::mgr()->untransformedPosition() : Vector2D{};
    if (!mon->logicalBox().containsPoint(ptr))
        return;

    const double goal = static_cast<double>(mon->m_cursorZoom->goal());
    if (std::abs(goal - g_state->lastSyncedExternal) > 1e-3) {
        g_state->lastSyncedExternal = goal;
        g_state->targetZoom         = std::clamp(goal, 1.0, 10.0);
        if (g_state->targetZoom <= 1.0001) {
            endDrag(true);
            g_state->monCams.clear();
        }
    }
}

void clampCamera(SMonitorCam& st, const Vector2D& monSize) {
    st.cam.x = std::clamp(st.cam.x, 0.0, std::max(0.0, monSize.x - st.cam.width));
    st.cam.y = std::clamp(st.cam.y, 0.0, std::max(0.0, monSize.y - st.cam.height));
}

void updateCameraForZoom(SMonitorCam& st, const Vector2D& monSize, const Vector2D& anchorLocal, float zoom) {
    if (!st.initialized || st.lastMonSize != monSize) {
        st.cam         = CBox{0.0, 0.0, monSize.x, monSize.y};
        st.lastZoom    = 1.0f;
        st.lastMonSize = monSize;
        st.initialized = true;
    }

    if (std::abs(zoom - st.lastZoom) > 1e-5f) {
        const double   newW = monSize.x / static_cast<double>(zoom);
        const double   newH = monSize.y / static_cast<double>(zoom);

        Vector2D frac{0.5, 0.5};
        if (st.cam.width > 1e-3 && st.cam.height > 1e-3) {
            frac.x = std::clamp((anchorLocal.x - st.cam.x) / st.cam.width, 0.0, 1.0);
            frac.y = std::clamp((anchorLocal.y - st.cam.y) / st.cam.height, 0.0, 1.0);
        }

        st.cam.x      = anchorLocal.x - frac.x * newW;
        st.cam.y      = anchorLocal.y - frac.y * newH;
        st.cam.width  = newW;
        st.cam.height = newH;
        st.lastZoom   = zoom;
        clampCamera(st, monSize);
    }
}

void registerMonitorDpmsListener(const PHLMONITOR& mon) {
    if (!g_state || !mon)
        return;

    for (const auto& entry : g_state->dpmsListeners) {
        if (entry.id == mon->m_id)
            return;
    }

    SMonitorDpmsListener entry;
    entry.id          = mon->m_id;
    WP<Monitor::CMonitor> weakMon = mon;
    entry.dpmsChanged = mon->m_events.dpmsChanged.listen([weakMon]() {
        auto m = weakMon.lock();
        if (!m || !g_state)
            return;
        // Reset zoom whenever DPMS turns off or back on so user never wakes to a zoomed screen
        if (g_state->targetZoom > 1.0 || g_state->dragState != eDragState::IDLE)
            resetZoomAndDrag(true);
    });
    g_state->dpmsListeners.emplace_back(std::move(entry));
}

// Hooks ----------------------------------------------------------------------

using FnZoomWithDetachedCamera = void (*)(void*, Render::CRenderContext&, CBox&);
using FnOnMouseMoved           = void (*)(void*, IPointer::SMotionEvent);

void hkZoomWithDetachedCamera(void* thisptr, Render::CRenderContext& ctx, CBox& result) {
    if (!g_state || !g_state->hookZoomWithDetachedCamera)
        return;

    auto orig = reinterpret_cast<FnZoomWithDetachedCamera>(g_state->hookZoomWithDetachedCamera->m_original);
    if (!orig)
        return;

    if (!thisptr || !g_pCompositor || g_pCompositor->m_isShuttingDown || !isPluginEnabled()) {
        orig(thisptr, ctx, result);
        return;
    }

    // Never zoom capture/snapshot/screenshare frames
    if (ctx.m_renderingCapture || ctx.m_renderingSnapshot || ctx.readOnlyEffects()) {
        orig(thisptr, ctx, result);
        return;
    }

    if (isSessionLockedSafe()) {
        if (g_state->targetZoom > 1.0 || g_state->dragState != eDragState::IDLE)
            resetZoomAndDrag(true);
        orig(thisptr, ctx, result);
        return;
    }

    PHLMONITOR mon = findMonitorByZoomCtrl(thisptr);
    if (!mon || !mon->m_enabled) {
        orig(thisptr, ctx, result);
        return;
    }

    syncExternalZoomIfChanged(mon);

    const double zoomD = effectiveZoomOnMonitor(mon);
    const float  zoom  = static_cast<float>(zoomD);
    if (zoom <= 1.0001f) {
        if (!g_state->monCams.empty())
            g_state->monCams.erase(mon->m_id);
        orig(thisptr, ctx, result);
        return;
    }

    const Vector2D monSize = mon->m_size;
    if (monSize.x <= 0.0 || monSize.y <= 0.0 || !Pointer::mgr()) {
        orig(thisptr, ctx, result);
        return;
    }

    const Vector2D ptrGlobal = Pointer::mgr()->untransformedPosition();
    Vector2D       anchor    = ptrGlobal - mon->m_position;
    anchor.x                 = std::clamp(anchor.x, 0.0, monSize.x);
    anchor.y                 = std::clamp(anchor.y, 0.0, monSize.y);

    auto& st = g_state->monCams[mon->m_id];
    updateCameraForZoom(st, monSize, anchor, zoom);

    // Safe reveal: if non-mouse warp/workspace switch moved the cursor outside the visible box,
    // shift camera by the minimum amount needed to bring the pointer into view once.
    if (anchor.x < st.cam.x)
        st.cam.x = anchor.x;
    else if (anchor.x > st.cam.x + st.cam.width)
        st.cam.x = anchor.x - st.cam.width;
    if (anchor.y < st.cam.y)
        st.cam.y = anchor.y;
    else if (anchor.y > st.cam.y + st.cam.height)
        st.cam.y = anchor.y - st.cam.height;
    clampCamera(st, monSize);

    const double scale = static_cast<double>(mon->m_scale);
    result.x           = -st.cam.x * zoomD * scale;
    result.y           = -st.cam.y * zoomD * scale;
    result.width       = monSize.x * zoomD * scale;
    result.height      = monSize.y * zoomD * scale;
}

void hkOnMouseMoved(void* thisptr, IPointer::SMotionEvent e) {
    if (!g_state || !g_state->hookOnMouseMoved)
        return;

    auto orig = reinterpret_cast<FnOnMouseMoved>(g_state->hookOnMouseMoved->m_original);
    if (!orig)
        return;

    if (!thisptr || !g_pCompositor || g_pCompositor->m_isShuttingDown || !isPluginEnabled()) {
        orig(thisptr, std::move(e));
        return;
    }

    // Fast path when unzoomed and idle: skip monitor scans and map lookups
    if (g_state->dragState == eDragState::IDLE && g_state->monCams.empty() && g_state->targetZoom <= 1.0001) {
        orig(thisptr, std::move(e));
        return;
    }

    // Handle simple grab-to-pan while SUPER+SHIFT+left is held
    if (g_state->dragState == eDragState::PANNING) {
        if (isSessionLockedSafe() || isPointerLockedSafe() || !g_pCompositor->m_sessionActive) {
            resetZoomAndDrag(true);
            orig(thisptr, std::move(e));
            return;
        }

        auto mon = g_state->panMonitor.lock();
        if (!mon || !mon->m_enabled) {
            endDrag(true);
            orig(thisptr, std::move(e));
            return;
        }

        const double zoom = effectiveZoomOnMonitor(mon);
        if (zoom <= 1.0001 || !hasSuperShiftHeld()) {
            endDrag(true);
            orig(thisptr, std::move(e));
            return;
        }

        if (!Pointer::mgr()) {
            endDrag(true);
            orig(thisptr, std::move(e));
            return;
        }

        const double panSpeed = cfgPanSpeed();
        auto&        st       = g_state->monCams[mon->m_id];
        Vector2D     anch     = Pointer::mgr()->untransformedPosition() - mon->m_position;
        anch.x                = std::clamp(anch.x, 0.0, mon->m_size.x);
        anch.y                = std::clamp(anch.y, 0.0, mon->m_size.y);
        updateCameraForZoom(st, mon->m_size, anch, static_cast<float>(zoom));

        st.cam.x -= e.delta.x * panSpeed / zoom;
        st.cam.y -= e.delta.y * panSpeed / zoom;
        clampCamera(st, mon->m_size);

        if (g_pHyprRenderer)
            g_pHyprRenderer->damageMonitor(mon);
        return;
    }

    // Normal (non-panning) cursor motion: confine pointer to the visible camera box
    // (camera stays frozen; only allow monitor crossing where visible box touches the monitor edge).
    if (Pointer::mgr() && !isSessionLockedSafe() && !isPointerLockedSafe()) {
        if (auto mon = findMonitorAtCursor()) {
            const double zoom = effectiveZoomOnMonitor(mon);
            auto         it   = g_state->monCams.find(mon->m_id);
            if (zoom > 1.0001 && it != g_state->monCams.end() && it->second.initialized) {
                const auto&    st        = it->second;
                const Vector2D ptrGlobal = Pointer::mgr()->untransformedPosition();
                const double   visLeft   = mon->m_position.x + st.cam.x;
                const double   visRight  = visLeft + st.cam.width;
                const double   visTop    = mon->m_position.y + st.cam.y;
                const double   visBottom = visTop + st.cam.height;

                constexpr double eps           = 0.01;
                constexpr double barrierThresh = 24.0;
                Vector2D         proposed      = ptrGlobal + e.delta;

                const double clampedY = (visBottom - eps > visTop + eps)
                                            ? std::clamp(proposed.y, visTop + eps, visBottom - eps)
                                            : (visTop + visBottom) * 0.5;
                const double clampedX = (visRight - eps > visLeft + eps)
                                            ? std::clamp(proposed.x, visLeft + eps, visRight - eps)
                                            : (visLeft + visRight) * 0.5;

                bool crossedX = false;
                if (proposed.x < visLeft) {
                    const double monLeftEdge = mon->m_position.x;
                    const auto   adj         = findMonitorAtPoint({monLeftEdge - 2.0, clampedY});
                    if (adj && adj->m_id != mon->m_id) {
                        g_state->edgeBarrierAccumX += (visLeft - proposed.x);
                        if (st.cam.x <= 1.0 || g_state->edgeBarrierAccumX >= barrierThresh) {
                            proposed.x                 = monLeftEdge - 2.0;
                            proposed.y                 = clampedY;
                            g_state->edgeBarrierAccumX = 0.0;
                            crossedX                   = true;
                        }
                    }
                    if (!crossedX)
                        proposed.x = visLeft + eps;
                } else if (proposed.x > visRight) {
                    const double monRightEdge = mon->m_position.x + mon->m_size.x;
                    const auto   adj          = findMonitorAtPoint({monRightEdge + 2.0, clampedY});
                    if (adj && adj->m_id != mon->m_id) {
                        g_state->edgeBarrierAccumX += (proposed.x - visRight);
                        if (st.cam.x + st.cam.width >= mon->m_size.x - 1.0 || g_state->edgeBarrierAccumX >= barrierThresh) {
                            proposed.x                 = monRightEdge + 2.0;
                            proposed.y                 = clampedY;
                            g_state->edgeBarrierAccumX = 0.0;
                            crossedX                   = true;
                        }
                    }
                    if (!crossedX)
                        proposed.x = visRight - eps;
                } else {
                    g_state->edgeBarrierAccumX = 0.0;
                }

                bool crossedY = false;
                if (!crossedX) {
                    if (proposed.y < visTop) {
                        const double monTopEdge = mon->m_position.y;
                        const auto   adj        = findMonitorAtPoint({clampedX, monTopEdge - 2.0});
                        if (adj && adj->m_id != mon->m_id) {
                            g_state->edgeBarrierAccumY += (visTop - proposed.y);
                            if (st.cam.y <= 1.0 || g_state->edgeBarrierAccumY >= barrierThresh) {
                                proposed.x                 = clampedX;
                                proposed.y                 = monTopEdge - 2.0;
                                g_state->edgeBarrierAccumY = 0.0;
                                crossedY                   = true;
                            }
                        }
                        if (!crossedY)
                            proposed.y = visTop + eps;
                    } else if (proposed.y > visBottom) {
                        const double monBottomEdge = mon->m_position.y + mon->m_size.y;
                        const auto   adj           = findMonitorAtPoint({clampedX, monBottomEdge + 2.0});
                        if (adj && adj->m_id != mon->m_id) {
                            g_state->edgeBarrierAccumY += (proposed.y - visBottom);
                            if (st.cam.y + st.cam.height >= mon->m_size.y - 1.0 || g_state->edgeBarrierAccumY >= barrierThresh) {
                                proposed.x                 = clampedX;
                                proposed.y                 = monBottomEdge + 2.0;
                                g_state->edgeBarrierAccumY = 0.0;
                                crossedY                   = true;
                            }
                        }
                        if (!crossedY)
                            proposed.y = visBottom - eps;
                    } else {
                        g_state->edgeBarrierAccumY = 0.0;
                    }
                }

                e.delta = proposed - ptrGlobal;
            }
        }
    }

    orig(thisptr, std::move(e));

    if (!Pointer::mgr() || isSessionLockedSafe() || isPointerLockedSafe())
        return;

    if (auto mon = findMonitorAtCursor()) {
        if (g_state->lastPointerMon != mon->m_id) {
            g_state->lastPointerMon = mon->m_id;
            if (g_state->targetZoom > 1.0001)
                damageAllMonitors();
        }
    }
}

// Input / System Event Listeners ---------------------------------------------

void onMouseAxis(const IPointer::SAxisEvent& e, Event::SCallbackInfo& info) {
    if (!isPluginEnabled())
        return;

    if (e.axis != WL_POINTER_AXIS_VERTICAL_SCROLL)
        return;

    if (isSessionLockedSafe()) {
        if (g_state->targetZoom > 1.0)
            resetZoomAndDrag(true);
        return;
    }

    if (isPointerLockedSafe())
        return;

    if (!hasSuperShiftExact())
        return;

    // Intercept SUPER+SHIFT+scroll cleanly
    info.cancelled = true;

    double notches = 0.0;
    if (std::abs(e.delta) > 1e-6) {
        // Negative delta = scroll up (zoom in); standard discrete wheel notch is ~15.0
        notches = -e.delta / 15.0;
    } else if (e.deltaDiscrete != 0) {
        const double denom = (std::abs(e.deltaDiscrete) >= 60) ? 120.0 : 1.0;
        notches            = -static_cast<double>(e.deltaDiscrete) / denom;
    }

    if (std::abs(notches) < 1e-6)
        return;

    const double step = cfgStepFactor();

    if (auto mon = findMonitorAtCursor())
        syncExternalZoomIfChanged(mon);

    const double next = g_state->targetZoom * std::pow(step, notches);
    setZoomFactor(next, true);
}

void onMouseButton(const IPointer::SButtonEvent& e, Event::SCallbackInfo& info) {
    if (!g_state || !isPluginEnabled())
        return;

    if (e.button != BTN_LEFT)
        return;

    if (isSessionLockedSafe()) {
        if (g_state->targetZoom > 1.0 || g_state->dragState != eDragState::IDLE)
            resetZoomAndDrag(true);
        return;
    }

    if (e.state == WL_POINTER_BUTTON_STATE_RELEASED) {
        if (g_state->swallowNextLeftRelease) {
            g_state->swallowNextLeftRelease = false;
            info.cancelled                  = true;
            return;
        }

        if (g_state->dragState == eDragState::PANNING) {
            info.cancelled = true;
            endDrag(false);
            return;
        }

        return;
    }

    // Pressed BTN_LEFT
    g_state->swallowNextLeftRelease = false;

    if (isPointerLockedSafe())
        return;

    if (!hasSuperShiftExact())
        return;

    auto mon = findMonitorAtCursor();
    if (!mon)
        return;

    syncExternalZoomIfChanged(mon);
    const double zoom = std::max(g_state->targetZoom, effectiveZoomOnMonitor(mon));
    if (zoom <= 1.0001) {
        // At 1.0x, pass through untouched
        return;
    }

    // Simple grab-to-pan: consume press, motion, and release completely
    info.cancelled     = true;
    g_state->dragState = eDragState::PANNING;
    g_state->panMonitor = mon;
    if (Pointer::Cursor::overrideController)
        Pointer::Cursor::overrideController->setOverride("grabbing", Pointer::Cursor::CURSOR_OVERRIDE_SPECIAL_ACTION);
}

void onKeyboardKey(const IKeyboard::SKeyEvent& e, Event::SCallbackInfo&) {
    if (!g_state)
        return;

    if (e.state == WL_KEYBOARD_KEY_STATE_RELEASED) {
        if (g_state->dragState == eDragState::PANNING && !hasSuperShiftHeld())
            endDrag(true);
    }
}

// Dispatcher & IPC & Lua -----------------------------------------------------

SDispatchResult handleZoomDispatch(const std::string& arg) {
    if (!g_state)
        return {.success = false, .error = "plugin not initialized"};

    if (isSessionLockedSafe()) {
        resetZoomAndDrag(true);
        return {};
    }

    const double step = cfgStepFactor();
    if (auto mon = findMonitorAtCursor())
        syncExternalZoomIfChanged(mon);

    if (arg == "in") {
        setZoomFactor(g_state->targetZoom * step, true);
    } else if (arg == "out") {
        setZoomFactor(g_state->targetZoom / step, true);
    } else if (arg == "reset") {
        resetZoomAndDrag(true);
    } else if (arg.rfind("set ", 0) == 0) {
        try {
            const std::string raw = arg.substr(4);
            std::size_t       pos = 0;
            const double      val = std::stod(raw, &pos);
            if (pos != raw.size() || !std::isfinite(val) || val <= 0.0)
                return {.success = false, .error = "invalid zoom factor"};
            setZoomFactor(val, true);
        } catch (...) {
            return {.success = false, .error = "invalid zoom factor"};
        }
    } else {
        return {.success = false, .error = "usage: zoom_pan <in|out|reset|set <val>>"};
    }
    return {};
}

IPC::Socket1::SResponse handleIpcCommand(const IPC::Socket1::SRequest& req) {
    if (!g_state)
        return {"error: plugin not initialized"};

    // req.command looks like "zoom_pan status" or "zoom_pan reset"
    std::string arg;
    const auto  sp = req.command.find(' ');
    if (sp != std::string::npos)
        arg = req.command.substr(sp + 1);

    if (arg.empty() || arg == "status") {
        if (auto mon = findMonitorAtCursor())
            syncExternalZoomIfChanged(mon);

        const double maxZ = cfgMaxZoom();
        const double step = cfgStepFactor();
        if (req.format == IPC::Socket1::FORMAT_JSON) {
            char buf[256];
            std::snprintf(buf, sizeof(buf),
                          "{\"plugin\":true,\"zoom\":%.4f,\"panning\":%s,\"step\":%.4f,\"max\":%.4f}",
                          g_state->targetZoom,
                          (g_state->dragState == eDragState::PANNING) ? "true" : "false",
                          step, maxZ);
            return {std::string(buf)};
        }
        char buf[128];
        std::snprintf(buf, sizeof(buf), "zoom: %.2fx (plugin: active, panning: %s)\n",
                      g_state->targetZoom,
                      (g_state->dragState == eDragState::PANNING) ? "yes" : "no");
        return {std::string(buf)};
    }

    const auto res = handleZoomDispatch(arg);
    if (!res.success)
        return {"error: " + res.error};
    return {"ok"};
}

int luaIsActive(lua_State* L) {
    lua_pushboolean(L, g_state != nullptr ? 1 : 0);
    return 1;
}

int luaReset(lua_State* L) {
    if (g_state)
        resetZoomAndDrag(true);
    return 0;
}

} // namespace

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    const std::string runningHash = __hyprland_api_get_hash();
    const std::string clientHash  = __hyprland_api_get_client_hash();
    if (runningHash != clientHash) {
        HyprlandAPI::addNotificationV2(PHANDLE, {
            {"text", std::string("Zoom plugin ABI mismatch — run hypr-zoom-rebuild")},
            {"time", uint64_t(5000)},
            {"color", CHyprColor(0xff, 0x55, 0x55, 0xff)},
        });
        throw std::runtime_error("hypr-zoom-pan: Hyprland version/ABI mismatch");
    }

    g_state = std::make_unique<SPluginState>();

    // Register plugin config options
    using namespace Config::Values;
    g_state->stepFactor    = makeShared<CFloatValue>("plugin:zoom_pan:step_factor", "Zoom multiplier per scroll notch", 1.2f, SFloatValueOptions{.min = 1.01f, .max = 3.0f});
    g_state->maxZoom       = makeShared<CFloatValue>("plugin:zoom_pan:max_zoom", "Maximum zoom factor", 4.0f, SFloatValueOptions{.min = 1.5f, .max = 10.0f});
    g_state->snapThreshold = makeShared<CFloatValue>("plugin:zoom_pan:snap_threshold", "Snap to 1.0 when within this distance", 0.02f, SFloatValueOptions{.min = 0.001f, .max = 0.2f});
    g_state->panSpeed      = makeShared<CFloatValue>("plugin:zoom_pan:pan_speed", "Pan speed multiplier", 1.0f, SFloatValueOptions{.min = 0.1f, .max = 5.0f});
    g_state->enabled       = makeShared<CBoolValue>("plugin:zoom_pan:enabled", "Enable zoom-pan plugin interception", true);

    HyprlandAPI::addConfigValueV2(PHANDLE, g_state->stepFactor);
    HyprlandAPI::addConfigValueV2(PHANDLE, g_state->maxZoom);
    HyprlandAPI::addConfigValueV2(PHANDLE, g_state->snapThreshold);
    HyprlandAPI::addConfigValueV2(PHANDLE, g_state->panSpeed);
    HyprlandAPI::addConfigValueV2(PHANDLE, g_state->enabled);

    // Find & hook CMonitorZoomController::zoomWithDetachedCamera
    {
        const auto matches = HyprlandAPI::findFunctionsByName(PHANDLE, "zoomWithDetachedCamera");
        void*      addr    = nullptr;
        for (const auto& m : matches) {
            if (m.demangled.find("CMonitorZoomController::zoomWithDetachedCamera") != std::string::npos) {
                addr = m.address;
                break;
            }
        }
        if (!addr) {
            g_state.reset();
            throw std::runtime_error("hypr-zoom-pan: failed to locate CMonitorZoomController::zoomWithDetachedCamera");
        }
        g_state->hookZoomWithDetachedCamera = HyprlandAPI::createFunctionHook(PHANDLE, addr, reinterpret_cast<void*>(&hkZoomWithDetachedCamera));
        if (!g_state->hookZoomWithDetachedCamera || !g_state->hookZoomWithDetachedCamera->hook()) {
            g_state.reset();
            throw std::runtime_error("hypr-zoom-pan: failed to hook zoomWithDetachedCamera");
        }
    }

    // Find & hook CInputManager::onMouseMoved
    {
        const auto matches = HyprlandAPI::findFunctionsByName(PHANDLE, "onMouseMoved");
        void*      addr    = nullptr;
        for (const auto& m : matches) {
            if (m.demangled.rfind("CInputManager::onMouseMoved(", 0) == 0) {
                addr = m.address;
                break;
            }
        }
        if (!addr) {
            if (g_state->hookZoomWithDetachedCamera) {
                HyprlandAPI::removeFunctionHook(PHANDLE, g_state->hookZoomWithDetachedCamera);
                g_state->hookZoomWithDetachedCamera = nullptr;
            }
            g_state.reset();
            throw std::runtime_error("hypr-zoom-pan: failed to locate CInputManager::onMouseMoved");
        }
        g_state->hookOnMouseMoved = HyprlandAPI::createFunctionHook(PHANDLE, addr, reinterpret_cast<void*>(&hkOnMouseMoved));
        if (!g_state->hookOnMouseMoved || !g_state->hookOnMouseMoved->hook()) {
            if (g_state->hookZoomWithDetachedCamera) {
                HyprlandAPI::removeFunctionHook(PHANDLE, g_state->hookZoomWithDetachedCamera);
                g_state->hookZoomWithDetachedCamera = nullptr;
            }
            g_state.reset();
            throw std::runtime_error("hypr-zoom-pan: failed to hook onMouseMoved");
        }
    }

    // Subscribe to EventBus events
    if (Event::bus()) {
        auto& ev = Event::bus()->m_events;

        g_state->listeners.emplace_back(ev.input.mouse.axis.listen([](IPointer::SAxisEvent a, Event::SCallbackInfo& info) {
            onMouseAxis(a, info);
        }));

        g_state->listeners.emplace_back(ev.input.mouse.button.listen([](IPointer::SButtonEvent b, Event::SCallbackInfo& info) {
            onMouseButton(b, info);
        }));

        g_state->listeners.emplace_back(ev.input.keyboard.key.listen([](IKeyboard::SKeyEvent k, Event::SCallbackInfo& info) {
            onKeyboardKey(k, info);
        }));

        g_state->listeners.emplace_back(ev.window.active.listen([](PHLWINDOW, Desktop::eFocusReason) {
            if (g_state && g_state->dragState != eDragState::IDLE)
                endDrag(true);
        }));

        g_state->listeners.emplace_back(ev.workspace.active.listen([](PHLWORKSPACE) {
            if (g_state && g_state->dragState != eDragState::IDLE)
                endDrag(true);
        }));

        g_state->listeners.emplace_back(ev.monitor.added.listen([](PHLMONITOR mon) {
            registerMonitorDpmsListener(mon);
        }));

        g_state->listeners.emplace_back(ev.monitor.preRemoved.listen([](PHLMONITOR mon) {
            if (!g_state || !mon)
                return;
            if (auto panMon = g_state->panMonitor.lock(); panMon && panMon->m_id == mon->m_id)
                endDrag(true);
            g_state->monCams.erase(mon->m_id);
            std::erase_if(g_state->dpmsListeners, [&mon](const SMonitorDpmsListener& d) {
                return d.id == mon->m_id;
            });
        }));

        g_state->listeners.emplace_back(ev.monitor.removed.listen([](PHLMONITOR mon) {
            if (!g_state || !mon)
                return;
            if (auto panMon = g_state->panMonitor.lock(); panMon && panMon->m_id == mon->m_id)
                endDrag(true);
            g_state->monCams.erase(mon->m_id);
        }));

        g_state->listeners.emplace_back(ev.config.preReload.listen([]() {
            if (!g_state)
                return;
            endDrag(true);
            g_state->monCams.clear();
        }));

        g_state->listeners.emplace_back(ev.config.reloaded.listen([]() {
            if (!g_state)
                return;
            g_state->configSeen = true;
            if (g_state->targetZoom > 1.0001 || g_state->dragState != eDragState::IDLE) {
                endDrag(true);
                g_state->monCams.clear();
                g_state->targetZoom         = 1.0;
                g_state->lastSyncedExternal = 1.0;
                restoreZoomStateDirect();
            }
        }));

        g_state->listeners.emplace_back(ev.render.preChecks.listen([](PHLMONITOR) {
            checkSuspendOrSessionReset();
        }));
    }

    // Session lock listener (never show a zoomed lock screen)
    if (g_pSessionLockManager) {
        g_state->listeners.emplace_back(g_pSessionLockManager->m_events.lock.listen([]() {
            resetZoomAndDrag(true);
        }));
        g_state->listeners.emplace_back(g_pSessionLockManager->m_events.unlock.listen([]() {
            resetZoomAndDrag(true);
        }));
    }

    // DPMS listeners for currently active monitors
    if (State::monitorState()) {
        for (const auto& mon : State::monitorState()->monitors())
            registerMonitorDpmsListener(mon);
    }

    // Dispatcher, IPC command, and Lua presence helper
    HyprlandAPI::addDispatcherV2(PHANDLE, "zoom_pan", handleZoomDispatch);
    g_state->ipcCommand = HyprlandAPI::registerHyprCtlCommand(PHANDLE, {
        .name    = "zoom_pan",
        .match   = IPC::Socket1::COMMAND_MATCH_PREFIX,
        .handler = handleIpcCommand,
    });
    HyprlandAPI::addLuaFunction(PHANDLE, "zoom_pan", "active", luaIsActive);
    HyprlandAPI::addLuaFunction(PHANDLE, "zoom_pan", "reset", luaReset);

    return {
        .name        = "hypr-zoom-pan",
        .description = "Scroll-to-zoom and click-and-drag panning for Hyprland",
        .author      = "local",
        .version     = "1.0.0",
    };
}

APICALL EXPORT void PLUGIN_EXIT() {
    if (!g_state)
        return;

    const bool shuttingDown = !g_pCompositor || g_pCompositor->m_isShuttingDown;
    endDrag(false);
    g_state->monCams.clear();

    if (!shuttingDown)
        restoreZoomStateDirect();

    if (g_state->ipcCommand) {
        HyprlandAPI::unregisterHyprCtlCommand(PHANDLE, g_state->ipcCommand);
        g_state->ipcCommand.reset();
    }
    HyprlandAPI::removeDispatcher(PHANDLE, "zoom_pan");
    HyprlandAPI::removeLuaFunction(PHANDLE, "zoom_pan", "reset");
    HyprlandAPI::removeLuaFunction(PHANDLE, "zoom_pan", "active");

    if (g_state->hookOnMouseMoved) {
        HyprlandAPI::removeFunctionHook(PHANDLE, g_state->hookOnMouseMoved);
        g_state->hookOnMouseMoved = nullptr;
    }
    if (g_state->hookZoomWithDetachedCamera) {
        HyprlandAPI::removeFunctionHook(PHANDLE, g_state->hookZoomWithDetachedCamera);
        g_state->hookZoomWithDetachedCamera = nullptr;
    }

    g_state->dpmsListeners.clear();
    g_state->listeners.clear();
    g_state.reset();
}
