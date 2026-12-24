#!/usr/bin/env bash
set -u

MODE="${1:---full}"

if [[ "$MODE" == "--bar" ]]; then
  awk '
  BEGIN {
    cpu_total = 0; cpu_idle = 0
    mem_total = 0; mem_avail = 0
    cpu_temp = -1
    gpu_load = -1; gpu_temp = -1; gpu_present = 0
  }
  FILENAME == "/proc/stat" && $1 == "cpu" {
    for (i = 2; i <= NF; i++) cpu_total += $i
    cpu_idle = $5 + $6
    nextfile
  }
  FILENAME == "/proc/meminfo" {
    if ($1 == "MemTotal:") mem_total = $2 * 1024
    else if ($1 == "MemAvailable:") mem_avail = $2 * 1024
  }
  END {
    printf "{\"cpuTotal\":%.0f,\"cpuIdle\":%.0f,\"memTotal\":%.0f,\"memUsed\":%.0f", cpu_total, cpu_idle, mem_total, (mem_total > mem_avail ? mem_total - mem_avail : 0)
  }
  ' /proc/stat /proc/meminfo

  # Fast CPU temp from hwmon
  cpu_temp="-1"
  best_prio=99
  for h in /sys/class/hwmon/hwmon*; do
    [[ -r "$h/name" ]] || continue
    read -r hname < "$h/name" 2>/dev/null || continue
    prio=99
    case "$hname" in
      k10temp|zenpower) prio=1 ;;
      coretemp) prio=2 ;;
      cpu_thermal|soc_thermal|thinkpad) prio=3 ;;
      acpitz) prio=10 ;;
      *) continue ;;
    esac
    if (( prio < best_prio )); then
      for t in "$h"/temp*_input; do
        [[ -r "$t" ]] || continue
        read -r raw < "$t" 2>/dev/null || continue
        if [[ "$raw" =~ ^[0-9]+$ ]] && (( raw > 0 )); then
          cpu_temp=$(( (raw + 500) / 1000 ))
          best_prio=$prio
          break
        fi
      done
    fi
  done

  # Fast GPU load
  gpu_present=0
  gpu_load=-1
  if command -v nvidia-smi >/dev/null 2>&1; then
    out=$(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>/dev/null | head -n1)
    if [[ "$out" =~ ^[0-9]+$ ]]; then
      gpu_present=1
      gpu_load="$out"
    fi
  fi
  if (( gpu_present == 0 )); then
    for card in /sys/class/drm/card[0-9]*; do
      [[ "$card" == *-* ]] && continue
      if [[ -r "$card/device/gpu_busy_percent" ]]; then
        read -r g < "$card/device/gpu_busy_percent" 2>/dev/null || g=""
        if [[ "$g" =~ ^[0-9]+$ ]]; then
          gpu_present=1
          gpu_load="$g"
          break
        fi
      fi
    done
  fi

  # Fast network rate
  net_present=0
  net_rx_bps="0"
  net_tx_bps="0"
  net_iface=$(awk 'NR>1 && $2=="00000000" { f=strtonum("0x"$4); if (and(f,1)) { print $7 " " $1 } }' /proc/net/route 2>/dev/null | sort -n | head -n1 | awk '{print $2}')
  if [[ -z "$net_iface" ]]; then
    for nd in /sys/class/net/*; do
      nb="${nd##*/}"
      case "$nb" in lo|docker*|br-*|veth*|virbr*|tun*|tap*) continue ;; esac
      if [[ -r "$nd/operstate" ]] && [[ "$(<"$nd/operstate")" == "up" ]]; then
        net_iface="$nb"
        break
      fi
    done
  fi
  if [[ -n "$net_iface" && -r "/sys/class/net/$net_iface/statistics/rx_bytes" && -r "/sys/class/net/$net_iface/statistics/tx_bytes" ]]; then
    net_present=1
    read -r rx_now < "/sys/class/net/$net_iface/statistics/rx_bytes" 2>/dev/null || rx_now=0
    read -r tx_now < "/sys/class/net/$net_iface/statistics/tx_bytes" 2>/dev/null || tx_now=0
    now_ts="${EPOCHREALTIME:-$(date +%s)}"
    barnet_file="/tmp/omarchy-sysmon-barnet-$(id -u)"
    if [[ -r "$barnet_file" ]]; then
      read -r prev_iface prev_ts prev_rx prev_tx < "$barnet_file" 2>/dev/null || true
      if [[ "${prev_iface:-}" == "$net_iface" ]]; then
        read -r net_rx_bps net_tx_bps < <(awk -v t1="$prev_ts" -v t2="$now_ts" -v r1="$prev_rx" -v r2="$rx_now" -v x1="$prev_tx" -v x2="$tx_now" '
          BEGIN {
            dt = t2 - t1
            rx = (dt >= 0.05 && dt <= 60 && r2 >= r1) ? (r2 - r1) / dt : 0
            tx = (dt >= 0.05 && dt <= 60 && x2 >= x1) ? (x2 - x1) / dt : 0
            printf "%.1f %.1f\n", rx, tx
          }')
      fi
    fi
    printf '%s %s %s %s\n' "$net_iface" "$now_ts" "$rx_now" "$tx_now" > "$barnet_file" 2>/dev/null || true
  fi

  printf ',"cpuTempC":%s,"gpuPresent":%s,"gpuLoad":%s,"netPresent":%s,"netRxBps":%s,"netTxBps":%s}\n' \
    "$cpu_temp" "$( (( gpu_present )) && echo true || echo false )" "$gpu_load" \
    "$( (( net_present )) && echo true || echo false )" "$net_rx_bps" "$net_tx_bps"
  exit 0
fi

exec python3 - "$@" <<'PYEOF'
import fcntl
import glob
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import time

MODE = sys.argv[1] if len(sys.argv) > 1 else "--full"
UID = os.getuid()
PAGE_SIZE = os.sysconf("SC_PAGE_SIZE")
CLK_TCK = os.sysconf("SC_CLK_TCK")


def read_text(path, default=""):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return default


def read_int(path, default=-1):
    raw = read_text(path)
    if not raw:
        return default
    try:
        return int(raw.split()[0])
    except ValueError:
        return default


def get_static_info():
    cache_path = f"/tmp/omarchy-sysmon-static-{UID}.json"
    if os.path.exists(cache_path):
        try:
            with open(cache_path, "r", encoding="utf-8") as f:
                cached = json.load(f)
            if time.time() - cached.get("_ts", 0) < 300:
                return cached
        except Exception:
            pass

    hostname = socket.gethostname() or read_text("/etc/hostname", "omarchy")
    omarchy_ver = ""
    try:
        out = subprocess.check_output(["omarchy", "version"], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
        omarchy_ver = re.sub(r"-[0-9]+$", "", out)
    except Exception:
        omarchy_ver = read_text(os.path.expanduser("~/.local/share/omarchy/version"), "")

    cpu_model = "Processor"
    cores = set()
    threads = 0
    for line in read_text("/proc/cpuinfo").splitlines():
        if line.startswith("model name") and cpu_model == "Processor":
            cpu_model = line.split(":", 1)[1].strip()
        elif line.startswith("processor"):
            threads += 1
        elif line.startswith("core id"):
            cores.add(line.split(":", 1)[1].strip())
    phys_cores = len(cores) if cores else max(1, threads)

    data = {
        "_ts": time.time(),
        "hostname": hostname,
        "omarchyVersion": omarchy_ver,
        "cpuModel": cpu_model,
        "cores": phys_cores,
        "threads": max(1, threads),
    }
    try:
        with open(cache_path, "w", encoding="utf-8") as f:
            json.dump(data, f)
    except OSError:
        pass
    return data


def get_cpu_metrics(static_info):
    total_jiffies = 0
    idle_jiffies = 0
    core_jiffies = []
    lines = read_text("/proc/stat").splitlines()
    for line in lines:
        parts = line.split()
        if not parts:
            continue
        if parts[0] == "cpu":
            vals = [int(x) for x in parts[1:] if x.isdigit()]
            total_jiffies = sum(vals)
            idle_jiffies = (vals[3] if len(vals) > 3 else 0) + (vals[4] if len(vals) > 4 else 0)
        elif re.match(r"^cpu\d+$", parts[0]):
            vals = [int(x) for x in parts[1:] if x.isdigit()]
            ctot = sum(vals)
            cidle = (vals[3] if len(vals) > 3 else 0) + (vals[4] if len(vals) > 4 else 0)
            core_jiffies.append((parts[0], ctot, cidle))

    core_loads = []
    if core_jiffies:
        core_state_path = f"/tmp/omarchy-sysmon-cores-{UID}.json"
        prev_cores = {}
        try:
            if os.path.exists(core_state_path):
                with open(core_state_path, "r", encoding="utf-8") as f:
                    prev_cores = json.load(f)
        except Exception:
            prev_cores = {}

        next_cores = {}
        for cname, ctot, cidle in core_jiffies:
            next_cores[cname] = [ctot, cidle]
            pct = 0.0
            prev = prev_cores.get(cname)
            if isinstance(prev, list) and len(prev) == 2:
                dt = ctot - int(prev[0])
                didle = max(0, cidle - int(prev[1]))
                if dt > 0:
                    pct = max(0.0, min(100.0, round(((dt - didle) / dt) * 100.0, 1)))
            core_loads.append(pct)
        try:
            with open(core_state_path, "w", encoding="utf-8") as f:
                json.dump(next_cores, f)
        except OSError:
            pass

    # Average clock in GHz
    freqs = []
    for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq"):
        v = read_int(p)
        if v > 0:
            freqs.append(v / 1_000_000.0)
    if not freqs:
        for line in read_text("/proc/cpuinfo").splitlines():
            if line.startswith("cpu MHz"):
                try:
                    freqs.append(float(line.split(":", 1)[1].strip()) / 1000.0)
                except ValueError:
                    pass
    avg_ghz = round(sum(freqs) / len(freqs), 2) if freqs else 0.0

    # Load averages
    load1 = load5 = load15 = 0.0
    load_parts = read_text("/proc/loadavg").split()
    if len(load_parts) >= 3:
        try:
            load1, load5, load15 = float(load_parts[0]), float(load_parts[1]), float(load_parts[2])
        except ValueError:
            pass

    # CPU temperature
    cpu_temp = -1
    best_prio = 99
    prio_map = {"k10temp": 1, "zenpower": 1, "coretemp": 2, "cpu_thermal": 3, "soc_thermal": 3, "thinkpad": 3, "acpitz": 10}
    for h in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
        name = read_text(os.path.join(h, "name"))
        prio = prio_map.get(name, 99)
        if prio >= best_prio:
            continue
        # Prefer Tctl / Tdie / Package id 0 if present
        candidates = []
        for tin in sorted(glob.glob(os.path.join(h, "temp*_input"))):
            val = read_int(tin)
            if val <= 0:
                continue
            lbl_path = tin.replace("_input", "_label")
            lbl = read_text(lbl_path).lower()
            score = 0 if any(k in lbl for k in ("tctl", "tdie", "package")) else 1
            candidates.append((score, round(val / 1000.0)))
        if candidates:
            candidates.sort(key=lambda x: x[0])
            cpu_temp = candidates[0][1]
            best_prio = prio

    return {
        "model": static_info["cpuModel"],
        "cores": static_info["cores"],
        "threads": static_info["threads"],
        "totalJiffies": total_jiffies,
        "idleJiffies": idle_jiffies,
        "coreLoads": core_loads,
        "avgClockGhz": avg_ghz,
        "tempC": cpu_temp,
        "load1": load1,
        "load5": load5,
        "load15": load15,
    }


def get_memory_metrics():
    info = {}
    for line in read_text("/proc/meminfo").splitlines():
        if ":" not in line:
            continue
        k, v = line.split(":", 1)
        parts = v.strip().split()
        if parts and parts[0].isdigit():
            info[k] = int(parts[0]) * 1024

    total = info.get("MemTotal", 0)
    avail = info.get("MemAvailable", info.get("MemFree", 0))
    used = max(0, total - avail)
    cached = info.get("Cached", 0)
    swap_total = info.get("SwapTotal", 0)
    swap_free = info.get("SwapFree", 0)
    swap_used = max(0, swap_total - swap_free)

    zram = {"present": False}
    if os.path.isdir("/sys/block/zram0"):
        mm = read_text("/sys/block/zram0/mm_stat").split()
        disksize = read_int("/sys/block/zram0/disksize", 0)
        algo_raw = read_text("/sys/block/zram0/comp_algorithm", "")
        m = re.search(r"\[([^\]]+)\]", algo_raw)
        algo = m.group(1) if m else (algo_raw.split()[0] if algo_raw else "zstd")
        if len(mm) >= 3 and disksize > 0:
            orig = int(mm[0])
            compr = int(mm[1])
            mem_used = int(mm[2])
            ratio = round(orig / compr, 1) if compr > 0 else 0.0
            zram = {
                "present": True,
                "name": "zram0",
                "algo": algo,
                "diskSizeBytes": disksize,
                "origBytes": orig,
                "comprBytes": compr,
                "memUsedBytes": mem_used,
                "ratio": ratio,
            }

    return {
        "totalBytes": total,
        "availableBytes": avail,
        "usedBytes": used,
        "cachedBytes": cached,
        "swapTotalBytes": swap_total,
        "swapUsedBytes": swap_used,
        "zram": zram,
    }


def get_total_cpu_jiffies():
    for line in read_text("/proc/stat").splitlines():
        if not line.startswith("cpu "):
            continue
        parts = line.split()
        vals = [int(x) for x in parts[1:] if x.isdigit()]
        total = sum(vals)
        idle = (vals[3] if len(vals) > 3 else 0) + (vals[4] if len(vals) > 4 else 0)
        return total, idle
    return 0, 0


def block_model_for_source(source):
    dev = re.sub(r"\[.*\]$", "", source)
    if not dev.startswith("/dev/"):
        return ""
    name = os.path.basename(os.path.realpath(dev))
    # nvme0n1p2 -> nvme0n1, sda2 -> sda, mmcblk0p1 -> mmcblk0
    base = re.sub(r"p\d+$", "", name) if re.match(r"^(nvme\d+n\d+|mmcblk\d+)p\d+$", name) else re.sub(r"\d+$", "", name)
    model = read_text(f"/sys/block/{base}/device/model")
    if not model and base.startswith("dm-"):
        slaves = glob.glob(f"/sys/block/{base}/slaves/*")
        if slaves:
            slave_name = os.path.basename(slaves[0])
            slave_base = re.sub(r"p\d+$", "", slave_name) if re.match(r"^(nvme\d+n\d+|mmcblk\d+)p\d+$", slave_name) else re.sub(r"\d+$", "", slave_name)
            model = read_text(f"/sys/block/{slave_base}/device/model")
    return " ".join(model.split())


def get_storage_metrics():
    valid_fs = {"btrfs", "ext4", "xfs", "f2fs", "zfs", "ntfs", "ntfs3", "exfat", "vfat"}
    mounts = []
    for line in read_text("/proc/mounts").splitlines():
        parts = line.split()
        if len(parts) < 3:
            continue
        src, target, fstype = parts[0], parts[1], parts[2]
        if fstype not in valid_fs or not src.startswith("/dev/"):
            continue
        # Decode octal escapes in /proc/mounts
        target = target.replace("\\040", " ")
        mounts.append((target, src, fstype))

    if not mounts:
        return {"mountedCount": 0, "drives": []}

    # Group by underlying device (ignoring subvolume /boot EFI unless alone)
    by_disk = {}
    for target, src, fstype in mounts:
        dev_base = re.sub(r"\[.*\]$", "", src)
        real_dev = os.path.realpath(dev_base)
        dev_name = os.path.basename(real_dev)
        parent = re.sub(r"p\d+$", "", dev_name) if re.match(r"^(nvme\d+n\d+|mmcblk\d+)p\d+$", dev_name) else re.sub(r"\d+$", "", dev_name)
        key = parent or real_dev
        by_disk.setdefault(key, []).append((target, src, fstype))

    drives = []
    for key, entries in by_disk.items():
        # Prefer "/" if present on this disk, otherwise non-/boot primary mount
        entries_sorted = sorted(entries, key=lambda e: (0 if e[0] == "/" else (2 if e[0].startswith("/boot") else 1), len(e[0])))
        primary_target, primary_src, primary_fs = entries_sorted[0]
        if primary_target.startswith("/boot") and len(by_disk) > 1:
            continue
        try:
            st = os.statvfs(primary_target)
        except OSError:
            continue
        total = st.f_blocks * st.f_frsize
        free = st.f_bavail * st.f_frsize
        used = max(0, (st.f_blocks - st.f_bfree) * st.f_frsize)
        if total <= 0:
            continue
        used_pct = round((used / total) * 100)
        extra_mounts = max(0, len([e for e in entries if e[0] != primary_target and not e[0].startswith("/boot")]))
        drives.append({
            "mount": primary_target,
            "model": block_model_for_source(primary_src) or key,
            "fstype": primary_fs,
            "totalBytes": total,
            "freeBytes": free,
            "usedBytes": used,
            "usedPercent": used_pct,
            "extraMounts": extra_mounts,
        })

    drives.sort(key=lambda d: (0 if d["mount"] == "/" else 1, d["mount"]))
    return {"mountedCount": len(drives), "drives": drives}


def get_gpu_metrics():
    # 1. Try NVIDIA
    if shutil.which("nvidia-smi"):
        try:
            out = subprocess.check_output(
                ["nvidia-smi", "--query-gpu=name,utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw,driver_version,clocks.current.graphics,clocks.max.graphics", "--format=csv,noheader,nounits"],
                text=True, stderr=subprocess.DEVNULL, timeout=1.5
            ).strip()
            if out:
                line = out.splitlines()[0]
                parts = [p.strip() for p in line.split(",")]
                if len(parts) >= 7:
                    def fnum(s, fallback=-1):
                        try:
                            return float(s)
                        except ValueError:
                            return fallback
                    cur_clk = round(fnum(parts[7], -1)) if len(parts) > 7 else -1
                    max_clk = round(fnum(parts[8], -1)) if len(parts) > 8 else -1
                    return {
                        "present": True,
                        "name": parts[0],
                        "loadPercent": round(fnum(parts[1], 0)),
                        "tempC": round(fnum(parts[2], -1)),
                        "vramUsedBytes": int(fnum(parts[3], 0) * 1024 * 1024),
                        "vramTotalBytes": int(fnum(parts[4], 0) * 1024 * 1024),
                        "powerW": round(fnum(parts[5], -1)),
                        "clockMhz": cur_clk,
                        "maxClockMhz": max_clk,
                        "driver": "nvidia",
                    }
        except Exception:
            pass

    # 2. Try sysfs DRM (AMD amdgpu / Intel)
    for card in sorted(glob.glob("/sys/class/drm/card[0-9]*")):
        if "-" in os.path.basename(card):
            continue
        dev_dir = os.path.join(card, "device")
        driver_link = os.path.join(dev_dir, "driver")
        driver = os.path.basename(os.path.realpath(driver_link)) if os.path.exists(driver_link) else ""
        if driver not in ("amdgpu", "i915", "xe"):
            continue

        load = read_int(os.path.join(dev_dir, "gpu_busy_percent"), -1)
        vram_used = read_int(os.path.join(dev_dir, "mem_info_vram_used"), 0)
        vram_total = read_int(os.path.join(dev_dir, "mem_info_vram_total"), 0)

        temp_c = -1
        power_w = -1
        clock_mhz = -1
        max_clock_mhz = -1

        for h in glob.glob(os.path.join(dev_dir, "hwmon/hwmon*")):
            t = read_int(os.path.join(h, "temp1_input"))
            if t > 0:
                temp_c = round(t / 1000.0)
            pw = read_int(os.path.join(h, "power1_average"))
            if pw < 0:
                pw = read_int(os.path.join(h, "power1_input"))
            if pw >= 0:
                power_w = round(pw / 1_000_000.0)
            fq = read_int(os.path.join(h, "freq1_input"))
            if fq > 0:
                clock_mhz = round(fq / 1_000_000.0)
            break

        # AMD pp_dpm_sclk gives current (*) and max MHz states
        sclk_raw = read_text(os.path.join(dev_dir, "pp_dpm_sclk"))
        if sclk_raw:
            freqs_mhz = []
            active_mhz = -1
            for sline in sclk_raw.splitlines():
                m = re.search(r"(\d+)\s*mhz", sline, re.IGNORECASE)
                if m:
                    val_mhz = int(m.group(1))
                    freqs_mhz.append(val_mhz)
                    if "*" in sline:
                        active_mhz = val_mhz
            if active_mhz >= 0:
                clock_mhz = active_mhz
            if freqs_mhz:
                max_clock_mhz = max(freqs_mhz)
        elif driver in ("i915", "xe"):
            cur_intel = read_int(os.path.join(card, "gt_cur_freq_mhz"))
            if cur_intel < 0:
                cur_intel = read_int(os.path.join(card, "gt/gt0/rps_cur_freq_mhz"))
            max_intel = read_int(os.path.join(card, "gt_max_freq_mhz"))
            if max_intel < 0:
                max_intel = read_int(os.path.join(card, "gt/gt0/rps_max_freq_mhz"))
            if cur_intel > 0:
                clock_mhz = cur_intel
            if max_intel > 0:
                max_clock_mhz = max_intel

        # Clean marketing GPU name cached by PCI slot
        uevent = read_text(os.path.join(dev_dir, "uevent"))
        slot_m = re.search(r"PCI_SLOT_NAME=([^\s]+)", uevent)
        slot = slot_m.group(1) if slot_m else os.path.basename(card)
        gpu_cache = f"/tmp/omarchy-sysmon-gpu-{UID}-{slot}.txt"
        gpu_name = read_text(gpu_cache)
        if not gpu_name and slot_m and shutil.which("lspci"):
            try:
                lout = subprocess.check_output(["lspci", "-mm", "-s", slot], text=True, stderr=subprocess.DEVNULL, timeout=1.5).strip()
                fields = re.findall(r'"([^"]*)"', lout)
                if len(fields) >= 3:
                    vendor, device = fields[1], fields[2]
                    if "AMD" in vendor:
                        inner = re.search(r"\[([^\]]+)\]", device)
                        if inner:
                            gpu_name = "AMD " + inner.group(1).split("/")[0].strip()
                        else:
                            gpu_name = "AMD " + device.strip()
                    elif "Intel" in vendor:
                        gpu_name = "Intel " + device
                    elif "NVIDIA" in vendor:
                        gpu_name = "NVIDIA " + device
                    else:
                        gpu_name = device
                    with open(gpu_cache, "w", encoding="utf-8") as f:
                        f.write(gpu_name)
            except Exception:
                pass
        if not gpu_name:
            gpu_name = "AMD Radeon Graphics" if driver == "amdgpu" else ("Intel Graphics" if driver in ("i915", "xe") else "GPU")

        return {
            "present": True,
            "name": gpu_name,
            "loadPercent": max(0, load) if load >= 0 else 0,
            "tempC": temp_c,
            "vramUsedBytes": max(0, vram_used),
            "vramTotalBytes": max(0, vram_total),
            "powerW": power_w,
            "clockMhz": clock_mhz,
            "maxClockMhz": max_clock_mhz,
            "driver": driver,
        }

    return {"present": False}


def get_thermal_metrics():
    nvme_temp = -1
    fan_rpm = -1
    nvme_candidates = []
    fan_candidates = []

    for h in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
        hname = read_text(os.path.join(h, "name"))
        if hname == "nvme":
            for tin in sorted(glob.glob(os.path.join(h, "temp*_input"))):
                val = read_int(tin)
                if val > 0:
                    lbl = read_text(tin.replace("_input", "_label")).lower()
                    score = 0 if "composite" in lbl else 1
                    nvme_candidates.append((score, round(val / 1000.0)))
        for fin in sorted(glob.glob(os.path.join(h, "fan*_input"))):
            fval = read_int(fin)
            if fval >= 0:
                fan_candidates.append(fval)

    if nvme_candidates:
        nvme_candidates.sort(key=lambda x: x[0])
        nvme_temp = nvme_candidates[0][1]
    if fan_candidates:
        nonzero = [f for f in fan_candidates if f > 0]
        fan_rpm = max(nonzero) if nonzero else fan_candidates[0]

    return {
        "nvmeTempC": nvme_temp,
        "fanRpm": fan_rpm,
    }


def get_network_metrics():
    routes = []
    for line in read_text("/proc/net/route").splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 7:
            iface, dest, flags_hex, metric = parts[0], parts[1], parts[3], parts[6]
            try:
                flags = int(flags_hex, 16)
                m = int(metric)
            except ValueError:
                continue
            if dest == "00000000" and (flags & 1):
                routes.append((m, iface))

    iface = ""
    if routes:
        routes.sort(key=lambda r: r[0])
        iface = routes[0][1]
    else:
        skip_prefixes = ("lo", "docker", "br-", "veth", "virbr", "tun", "tap")
        for net_dir in sorted(glob.glob("/sys/class/net/*")):
            name = os.path.basename(net_dir)
            if any(name == p or name.startswith(p) for p in skip_prefixes):
                continue
            if read_text(os.path.join(net_dir, "operstate")) == "up":
                iface = name
                break

    if not iface:
        return {"present": False, "iface": "", "ip": "", "rxBytes": 0, "txBytes": 0, "rxBps": 0.0, "txBps": 0.0}

    ip_addr = ""
    try:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            packed = fcntl.ioctl(sock.fileno(), 0x8915, struct.pack("256s", iface[:15].encode()))
            ip_addr = socket.inet_ntoa(packed[20:24])
        finally:
            sock.close()
    except OSError:
        pass

    rx_bytes = max(0, read_int(f"/sys/class/net/{iface}/statistics/rx_bytes", 0))
    tx_bytes = max(0, read_int(f"/sys/class/net/{iface}/statistics/tx_bytes", 0))

    now = time.monotonic()
    rx_bps = 0.0
    tx_bps = 0.0
    net_state_path = f"/tmp/omarchy-sysmon-net-{UID}.json"
    if os.path.exists(net_state_path):
        try:
            with open(net_state_path, "r", encoding="utf-8") as f:
                prev = json.load(f)
            if prev.get("iface") == iface:
                dt = now - float(prev.get("ts", 0))
                if 0.05 <= dt <= 60.0:
                    drx = rx_bytes - int(prev.get("rx", rx_bytes))
                    dtx = tx_bytes - int(prev.get("tx", tx_bytes))
                    if drx >= 0:
                        rx_bps = round(drx / dt, 1)
                    if dtx >= 0:
                        tx_bps = round(dtx / dt, 1)
        except Exception:
            pass

    try:
        with open(net_state_path, "w", encoding="utf-8") as f:
            json.dump({"iface": iface, "ts": now, "rx": rx_bytes, "tx": tx_bytes}, f)
    except OSError:
        pass

    is_wireless = os.path.isdir(f"/sys/class/net/{iface}/wireless")

    return {
        "present": True,
        "iface": iface,
        "ip": ip_addr,
        "wireless": is_wireless,
        "rxBytes": rx_bytes,
        "txBytes": tx_bytes,
        "rxBps": rx_bps,
        "txBps": tx_bps,
    }


def normalize_proc_name(pid, comm):
    name = comm
    # Resolve full binary name for truncated comms or browser/Electron helper names
    helper_comms = {
        "Isolated Web Co", "Web Content", "WebExtensions", "Privileged Cont",
        "RDD Process", "Socket Process", "Utility Process", "chrome_crashpad",
        "electron", "node-MainThread",
    }
    if len(comm) >= 15 or comm in helper_comms or comm == "exe" or " " in comm:
        try:
            exe = os.readlink(f"/proc/{pid}/exe")
            base = os.path.basename(exe.split(" (deleted)")[0])
            if base and base not in ("exe", "ld-linux-x86-64.so.2", "python3", "python", "node", "bash", "sh"):
                name = base
        except OSError:
            pass
    if name in ("code", "code-oss", "code-insiders"):
        return "VSCode"
    if name.startswith("firefox"):
        return "firefox"
    return name


CRITICAL_PROCS = {
    "systemd", "systemd-journal", "systemd-journald", "systemd-udevd",
    "systemd-logind", "systemd-resolve", "systemd-resolved", "systemd-oomd",
    "systemd-timesyn", "systemd-timesyncd", "dbus-daemon", "dbus-broker",
    "sddm", "sddm-helper", "uwsm", "hyprland", "xwayland", "quickshell",
    "polkitd", "gnome-keyring-daemon", "xdg-desktop-portal",
    "xdg-desktop-portal-hyprland", "xdg-desktop-portal-gtk",
}

SERVICE_PROCS = {
    "networkmanager", "wpa_supplicant", "bluetoothd", "bt-agent",
    "pipewire", "pipewire-pulse", "wireplumber", "upowerd", "udisksd",
    "power-profiles-daemon", "power-profiles-", "cupsd", "dockerd",
    "containerd", "containerd-shim", "docker-proxy", "dconf-service",
    "gvfsd", "gvfsd-fuse", "gvfsd-metadata", "gvfs-udisks2-volume-monitor",
    "gvfs-mtp-volume-monitor", "at-spi-bus-launcher", "at-spi2-registryd",
    "xdg-document-portal", "xdg-permission-store", "fcitx5",
}


def classify_process(name, pid, proc_uid):
    low = name.lower()
    if pid <= 2 or low in CRITICAL_PROCS:
        return "critical"
    if low in SERVICE_PROCS or proc_uid != UID:
        return "service"
    return "user"


def collect_all_processes(total_jiffies):
    state_path = f"/tmp/omarchy-sysmon-proc-{UID}.json"
    prev_ticks = {}
    prev_total = 0
    if os.path.exists(state_path):
        try:
            with open(state_path, "r", encoding="utf-8") as f:
                st = json.load(f)
            prev_total = st.get("total", 0)
            prev_ticks = st.get("procs", {})
        except Exception:
            pass

    delta_total = total_jiffies - prev_total
    curr_ticks = {}
    procs = []

    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        pid = entry.name
        try:
            proc_uid = entry.stat().st_uid
            with open(f"/proc/{pid}/stat", "r", encoding="utf-8", errors="replace") as f:
                stat_raw = f.read()
            rparen = stat_raw.rfind(")")
            if rparen < 0:
                continue
            lparen = stat_raw.find("(")
            comm = stat_raw[lparen + 1:rparen]
            rest = stat_raw[rparen + 2:].split()
            if len(rest) < 22:
                continue
            state_ch = rest[0]
            ppid = int(rest[1])
            utime = int(rest[11])
            stime = int(rest[12])
            rss_pages = int(rest[21])
            proc_ticks = utime + stime
            rss_bytes = rss_pages * PAGE_SIZE
            # Skip kernel threads
            if ppid == 2 or int(pid) == 2 or (rss_bytes <= 0 and proc_ticks == 0):
                continue

            curr_ticks[pid] = proc_ticks
            cpu_pct = 0.0
            if delta_total > 0 and pid in prev_ticks:
                dt = proc_ticks - prev_ticks[pid]
                if dt >= 0:
                    cpu_pct = round((dt / delta_total) * 100.0, 1)

            procs.append({
                "pid": int(pid),
                "ppid": ppid,
                "uid": proc_uid,
                "state": state_ch,
                "comm": comm,
                "cpu": min(100.0, cpu_pct),
                "rssBytes": rss_bytes,
            })
        except (OSError, ValueError, IndexError):
            continue

    try:
        with open(state_path, "w", encoding="utf-8") as f:
            json.dump({"total": total_jiffies, "procs": curr_ticks}, f)
    except OSError:
        pass

    return procs


def parse_fdinfo_bytes(val_str, unit_str):
    try:
        val = int(val_str)
    except ValueError:
        return 0
    unit = (unit_str or "B").lower()
    if unit == "kib" or unit == "kb":
        return val * 1024
    if unit == "mib" or unit == "mb":
        return val * 1024 * 1024
    if unit == "gib" or unit == "gb":
        return val * 1024 * 1024 * 1024
    return val


def collect_process_gpu():
    """Return dict[pid_int -> {'gpu': float, 'vramBytes': int, 'gttBytes': int}]."""
    state_path = f"/tmp/omarchy-sysmon-gpuproc-{UID}.json"
    now_ns = time.monotonic_ns()
    prev_ts_ns = 0
    prev_clients = {}
    if os.path.exists(state_path):
        try:
            with open(state_path, "r", encoding="utf-8") as f:
                st = json.load(f)
            prev_ts_ns = int(st.get("tsNs", 0))
            prev_clients = st.get("clients", {})
        except Exception:
            pass

    dt_ns = now_ns - prev_ts_ns if (prev_ts_ns > 0 and now_ns > prev_ts_ns) else 0
    # Guard against huge stale intervals (e.g. popup reopened after hours)
    valid_dt = 50_000_000 <= dt_ns <= 60_000_000_000

    curr_clients = {}
    by_pid = {}

    mem_re = re.compile(r"^drm-memory-(vram|gtt):\s*(\d+)\s*([KMGT]?i?B)?", re.MULTILINE | re.IGNORECASE)
    eng_re = re.compile(r"^drm-engine-(?:gfx|compute|render|3d|rcs|ccs):\s*(\d+)", re.MULTILINE | re.IGNORECASE)
    cid_re = re.compile(r"^drm-client-id:\s*(\d+)", re.MULTILINE)
    pdev_re = re.compile(r"^drm-pdev:\s*(\S+)", re.MULTILINE)

    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        pid_str = entry.name
        fd_dir = f"/proc/{pid_str}/fd"
        seen_clients = set()
        pid_vram = 0
        pid_gtt = 0
        pid_delta_ns = 0
        found_drm = False
        try:
            for fd in os.scandir(fd_dir):
                try:
                    tgt = os.readlink(fd.path)
                except OSError:
                    continue
                if not tgt.startswith("/dev/dri/"):
                    continue
                try:
                    with open(f"/proc/{pid_str}/fdinfo/{fd.name}", "r", encoding="utf-8", errors="replace") as f:
                        txt = f.read()
                except OSError:
                    continue
                if "drm-client-id" not in txt and "drm-engine-" not in txt and "drm-memory-" not in txt:
                    continue
                cm = cid_re.search(txt)
                pm = pdev_re.search(txt)
                ckey = f"{pm.group(1) if pm else ''}:{cm.group(1) if cm else fd.name}"
                if ckey in seen_clients:
                    continue
                seen_clients.add(ckey)
                found_drm = True

                eng_ns = 0
                for em in eng_re.finditer(txt):
                    eng_ns += int(em.group(1))
                for mm in mem_re.finditer(txt):
                    kind = mm.group(1).lower()
                    bval = parse_fdinfo_bytes(mm.group(2), mm.group(3))
                    if kind == "vram":
                        pid_vram += bval
                    elif kind == "gtt":
                        pid_gtt += bval

                state_key = f"{pid_str}|{ckey}"
                curr_clients[state_key] = eng_ns
                if valid_dt and state_key in prev_clients:
                    d_eng = eng_ns - int(prev_clients[state_key])
                    if d_eng >= 0:
                        pid_delta_ns += d_eng
        except OSError:
            continue

        if found_drm:
            gpu_pct = round((pid_delta_ns / dt_ns) * 100.0, 1) if valid_dt else 0.0
            by_pid[int(pid_str)] = {
                "gpu": max(0.0, min(100.0, gpu_pct)),
                "vramBytes": pid_vram,
                "gttBytes": pid_gtt,
            }

    # Optional NVIDIA fallback if no DRM fdinfo clients were found
    if not by_pid and shutil.which("nvidia-smi"):
        try:
            out = subprocess.check_output(
                ["nvidia-smi", "--query-compute-apps=pid,used_memory", "--format=csv,noheader,nounits"],
                text=True, stderr=subprocess.DEVNULL, timeout=1.0
            ).strip()
            for line in out.splitlines():
                parts = [p.strip() for p in line.split(",")]
                if len(parts) >= 2 and parts[0].isdigit():
                    try:
                        vram_b = int(float(parts[1]) * 1024 * 1024)
                    except ValueError:
                        vram_b = 0
                    by_pid[int(parts[0])] = {"gpu": 0.0, "vramBytes": vram_b, "gttBytes": 0}
        except Exception:
            pass

    try:
        with open(state_path, "w", encoding="utf-8") as f:
            json.dump({"tsNs": now_ns, "clients": curr_clients}, f)
    except OSError:
        pass

    return by_pid


def get_processes(total_jiffies):
    procs = collect_all_processes(total_jiffies)
    gpu_by_pid = collect_process_gpu()

    enriched = []
    groups = {}
    for p in procs:
        ginfo = gpu_by_pid.get(p["pid"])
        name = normalize_proc_name(str(p["pid"]), p["comm"])
        item = {
            "pid": p["pid"],
            "name": name,
            "cpu": p["cpu"],
            "rssBytes": p["rssBytes"],
            "gpu": ginfo["gpu"] if ginfo else 0.0,
            "gpuVramBytes": ginfo["vramBytes"] if ginfo else 0,
            "gpuGttBytes": ginfo["gttBytes"] if ginfo else 0,
        }
        enriched.append(item)
        grp = groups.setdefault(name, {"cpu": 0.0, "rss": 0, "gpu": 0.0, "vram": 0, "gtt": 0, "items": []})
        grp["cpu"] += item["cpu"]
        grp["rss"] += item["rssBytes"]
        grp["gpu"] += item["gpu"]
        grp["vram"] += item["gpuVramBytes"]
        grp["gtt"] += item["gpuGttBytes"]
        grp["items"].append(item)

    # Keep ALL child processes belonging to top groups for CPU, RAM, and GPU
    # so expanding a group always shows every process under it.
    top_names = set()
    for name, _ in sorted(groups.items(), key=lambda kv: (kv[1]["cpu"], kv[1]["rss"]), reverse=True)[:12]:
        top_names.add(name)
    for name, _ in sorted(groups.items(), key=lambda kv: (kv[1]["rss"], kv[1]["cpu"]), reverse=True)[:12]:
        top_names.add(name)
    for name, _ in sorted(groups.items(), key=lambda kv: (kv[1]["gpu"], kv[1]["vram"], kv[1]["gtt"], kv[1]["rss"]), reverse=True)[:12]:
        top_names.add(name)

    merged = []
    for name in top_names:
        merged.extend(groups[name]["items"])
    return merged


GENERIC_DESKTOP_EXEC_NAMES = {
    "sh", "bash", "zsh", "fish", "dash", "env", "python", "python3", "node",
    "npm", "npx", "flatpak", "snap", "gio", "dbus-launch", "uwsm-app",
    "xdg-terminal-exec", "omarchy-launch-floating-terminal-with-presentation",
    "foot", "footclient", "kitty", "alacritty", "ghostty", "wezterm",
}


def _desktop_exec_name(cmd):
    cleaned = _clean_desktop_exec(cmd)
    if not cleaned:
        return ""
    for raw in cleaned.split():
        tok = raw.strip("\"'")
        if not tok:
            continue
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tok):
            continue
        if os.path.basename(tok) == "env":
            continue
        return os.path.basename(tok)
    return ""


def get_desktop_app_index():
    dirs = []
    xdg_home = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
    dirs.append(os.path.join(xdg_home, "applications"))
    xdg_dirs = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
    for d in xdg_dirs.split(":"):
        if d:
            dirs.append(os.path.join(d, "applications"))
    dirs.extend([
        os.path.expanduser("~/.local/share/flatpak/exports/share/applications"),
        "/var/lib/flatpak/exports/share/applications",
    ])

    by_id = {}
    entries = []
    seen_dirs = set()
    for d in dirs:
        if d in seen_dirs:
            continue
        seen_dirs.add(d)
        try:
            names = sorted(os.listdir(d))
        except OSError:
            continue
        for fn in names:
            if not fn.endswith(".desktop"):
                continue
            did = fn[:-8]
            if did.lower() in by_id:
                continue
            data = parse_desktop_entry(os.path.join(d, fn))
            if not data:
                continue
            if data.get("Type", "Application") != "Application":
                continue
            if _desktop_bool(data.get("Hidden"), False):
                continue
            if _desktop_bool(data.get("Terminal"), False):
                continue
            entry = {
                "id": did,
                "name": (data.get("Name") or did).strip(),
                "icon": (data.get("Icon") or "").strip(),
                "wmClass": (data.get("StartupWMClass") or "").strip(),
                "execName": _desktop_exec_name(data.get("Exec", "")),
                "noDisplay": _desktop_bool(data.get("NoDisplay"), False),
            }
            by_id[did.lower()] = entry
            entries.append(entry)

    # Exec basenames such as "omarchy-agent" are shared by several entries and
    # would attribute one app's process to an unrelated launcher, so only map
    # an Exec basename when a single app uses it.
    exec_counts = {}
    for entry in entries:
        ex = entry["execName"].lower()
        if ex and ex not in GENERIC_DESKTOP_EXEC_NAMES:
            exec_counts[ex] = exec_counts.get(ex, 0) + 1

    by_key = {}
    for entry in entries:
        for key, allow_generic in (
            (entry["id"], True),
            (entry["wmClass"], True),
            (entry["execName"], False),
        ):
            kl = key.strip().lower()
            if not kl:
                continue
            if not allow_generic:
                if kl in GENERIC_DESKTOP_EXEC_NAMES or exec_counts.get(kl, 0) > 1:
                    continue
            prev = by_key.get(kl)
            if prev is None or (prev["noDisplay"] and not entry["noDisplay"]):
                by_key[kl] = entry
    return {"byId": by_id, "byKey": by_key}


def _desktop_app_key(entry):
    if not entry:
        return ""
    return (entry.get("wmClass") or entry.get("id") or "").strip().lower()


def _unescape_systemd_unit(name):
    return re.sub(r"\\x([0-9a-fA-F]{2})", lambda m: chr(int(m.group(1), 16)), name)


def _desktop_entry_for_process(pid, proc_name, exe_name, index):
    by_id = index["byId"]
    by_key = index["byKey"]

    # Omarchy/uwsm starts desktop apps in app-<desktop-id>-<pid>.scope (or an
    # app-<desktop-id>@autostart.service), which gives us an exact desktop id.
    unit = ""
    raw_cgroup = read_text(f"/proc/{pid}/cgroup")
    for line in raw_cgroup.splitlines():
        parts = line.split(":")
        if len(parts) >= 3:
            unit = parts[2].strip().rsplit("/", 1)[-1]
            if unit:
                break
    m = re.match(r"^app-(.+)\.(scope|service)$", unit)
    if m:
        raw_id = _unescape_systemd_unit(m.group(1))
        if m.group(2) == "service":
            raw_id = raw_id.split("@", 1)[0]
        for cand in (
            raw_id,
            re.sub(r"-\d+$", "", raw_id),
            re.sub(r"-[0-9a-fA-F]{8}$", "", raw_id),
        ):
            entry = by_id.get(cand.strip().lower())
            if entry:
                return entry

    # Desktop entries launched through GIO record their .desktop path in the env.
    try:
        with open(f"/proc/{pid}/environ", "rb") as f:
            env_items = f.read(65536).split(b"\0")
        for item in env_items:
            if not item.startswith(b"GIO_LAUNCHED_DESKTOP_FILE="):
                continue
            desktop_path = item.split(b"=", 1)[1].decode("utf-8", "replace")
            did = os.path.basename(desktop_path)
            if did.endswith(".desktop"):
                did = did[:-8]
            entry = by_id.get(did.strip().lower())
            if entry:
                return entry
    except OSError:
        pass

    # Fall back to the desktop id, StartupWMClass, or Exec basename.
    for key in (proc_name.lower(), exe_name.lower()):
        if not key:
            continue
        entry = by_key.get(key)
        if entry:
            return entry
    return None


def _read_exe_name(pid):
    try:
        exe = os.readlink(f"/proc/{pid}/exe").split(" (deleted)")[0]
        return os.path.basename(exe)
    except OSError:
        return ""


def get_tasks_payload(total_jiffies, mem_info):
    procs = collect_all_processes(total_jiffies)
    # Build children map so we can attribute child processes to GUI app PIDs
    children_map = {}
    proc_by_pid = {}
    for p in procs:
        proc_by_pid[p["pid"]] = p
        children_map.setdefault(p["ppid"], []).append(p["pid"])

    # Normalize top processes (keep full groups up to 220 procs so expanding always shows children)
    procs_sorted = sorted(procs, key=lambda p: (p["rssBytes"], p["cpu"]), reverse=True)[:220]
    norm_procs = []
    procs_by_name_lower = {}
    for p in procs_sorted:
        name = normalize_proc_name(str(p["pid"]), p["comm"])
        risk = classify_process(name, p["pid"], p["uid"])
        owned = (p["uid"] == UID)
        item = {
            "pid": p["pid"],
            "ppid": p["ppid"],
            "name": name,
            "state": p["state"],
            "risk": risk,
            "owned": owned,
            "cpu": p["cpu"],
            "rssBytes": p["rssBytes"],
        }
        norm_procs.append(item)
        procs_by_name_lower.setdefault(name.lower(), []).append(item)

    desktop_index = get_desktop_app_index()

    # Collect running GUI apps from Hyprland
    apps = []
    claimed_pids = set()
    window_apps_by_key = {}
    if shutil.which("hyprctl"):
        try:
            out = subprocess.check_output(["hyprctl", "clients", "-j"], text=True, stderr=subprocess.DEVNULL, timeout=1.0)
            clients = json.loads(out)
            if isinstance(clients, list):
                by_class = {}
                for c in clients:
                    cls = str(c.get("class") or c.get("initialClass") or "").strip()
                    if not cls:
                        continue
                    grp = by_class.setdefault(cls, {
                        "class": cls,
                        "titles": [],
                        "winPids": set(),
                        "addresses": [],
                        "workspaces": set(),
                    })
                    title = str(c.get("title") or "").strip()
                    if title and title not in grp["titles"]:
                        grp["titles"].append(title)
                    wpid = int(c.get("pid") or 0)
                    if wpid > 0:
                        grp["winPids"].add(wpid)
                    addr = str(c.get("address") or "")
                    if addr:
                        grp["addresses"].append(addr)
                    ws = c.get("workspace", {})
                    if isinstance(ws, dict) and ws.get("id") is not None:
                        grp["workspaces"].add(int(ws["id"]))

                for cls, grp in by_class.items():
                    # Expand PIDs via process tree + matching process name
                    app_pids = set()
                    queue = list(grp["winPids"])
                    while queue:
                        cur = queue.pop()
                        if cur in app_pids:
                            continue
                        if cur in proc_by_pid:
                            app_pids.add(cur)
                        for ch in children_map.get(cur, []):
                            if ch not in app_pids:
                                queue.append(ch)
                    cls_key = cls.lower()
                    for p in procs_by_name_lower.get(cls_key, []):
                        app_pids.add(p["pid"])

                    # Fallback if window pid wasn't in our scanned map
                    if not app_pids:
                        app_pids = set(grp["winPids"])
                    claimed_pids.update(app_pids)

                    display_name = cls
                    if cls_key == "antigravity-ide":
                        display_name = "Antigravity IDE"
                    elif cls_key == "org.omarchy.agent":
                        display_name = grp["titles"][0] if grp["titles"] else "Omarchy Agent"
                    elif cls_key in ("code", "code-oss"):
                        display_name = "VSCode"

                    app = {
                        "name": display_name,
                        "appClass": cls,
                        "title": grp["titles"][0] if grp["titles"] else display_name,
                        "windowCount": len(grp["addresses"]),
                        "address": grp["addresses"][0] if grp["addresses"] else "",
                        "pids": sorted(app_pids),
                        "processCount": len(app_pids),
                        "cpu": 0.0,
                        "rssBytes": 0,
                        "background": False,
                    }
                    apps.append(app)

                    entry = desktop_index["byKey"].get(cls_key) or desktop_index["byId"].get(cls_key)
                    app_keys = {cls_key}
                    if entry:
                        app_keys.add(_desktop_app_key(entry))
                        app_keys.add(entry["id"].lower())
                        if entry["wmClass"]:
                            app_keys.add(entry["wmClass"].lower())
                    for key in app_keys:
                        if key:
                            window_apps_by_key[key] = app
        except Exception:
            pass

    # Find GUI apps that are still running without a window (tray/background apps)
    bg_groups = {}
    assigned_bg = set(claimed_pids)
    for p in sorted(procs, key=lambda item: item["pid"]):
        pid = p["pid"]
        if pid in assigned_bg or p["uid"] != UID:
            continue
        proc_name = normalize_proc_name(str(pid), p["comm"])
        if classify_process(proc_name, pid, p["uid"]) != "user":
            continue
        exe_name = _read_exe_name(pid)
        entry = _desktop_entry_for_process(pid, proc_name, exe_name, desktop_index)
        if not entry:
            continue
        app_key = _desktop_app_key(entry)
        if not app_key:
            continue

        # Pull in this app's helper processes that are not already attributed
        # to a window app.
        member_pids = [pid]
        assigned_bg.add(pid)
        stack = [pid]
        while stack:
            cur = stack.pop()
            for ch in children_map.get(cur, []):
                if ch in assigned_bg:
                    continue
                child = proc_by_pid.get(ch)
                if not child or child["uid"] != UID:
                    continue
                assigned_bg.add(ch)
                member_pids.append(ch)
                stack.append(ch)

        win_app = window_apps_by_key.get(app_key)
        if win_app is None:
            for key in (entry["id"], entry["wmClass"]):
                kl = key.strip().lower()
                if kl and kl in window_apps_by_key:
                    win_app = window_apps_by_key[kl]
                    break
        if win_app is not None:
            win_app["pids"] = sorted(set(win_app["pids"]) | set(member_pids))
        else:
            grp = bg_groups.get(app_key)
            if grp is None:
                bg_groups[app_key] = {"entry": entry, "pids": set(member_pids)}
            else:
                grp["pids"].update(member_pids)

    def fill_app_totals(app):
        pid_set = set(app["pids"])
        cpu_sum = round(sum(proc_by_pid[pid]["cpu"] for pid in pid_set if pid in proc_by_pid), 1)
        rss_sum = sum(proc_by_pid[pid]["rssBytes"] for pid in pid_set if pid in proc_by_pid)
        app["pids"] = sorted(pid_set)
        app["processCount"] = len(pid_set)
        app["cpu"] = min(100.0, cpu_sum)
        app["rssBytes"] = rss_sum

    for app in apps:
        fill_app_totals(app)

    for app_key, grp in bg_groups.items():
        pid_set = set(grp["pids"])
        if not pid_set:
            continue
        entry = grp["entry"]
        display_name = entry["name"] or entry["id"]
        app_class = entry["wmClass"] or entry["id"]
        app = {
            "name": display_name,
            "appClass": app_class,
            "title": display_name,
            "windowCount": 0,
            "address": "",
            "pids": sorted(pid_set),
            "processCount": len(pid_set),
            "cpu": 0.0,
            "rssBytes": 0,
            "background": True,
        }
        fill_app_totals(app)
        apps.append(app)

    apps.sort(key=lambda a: (a["rssBytes"], a["cpu"]), reverse=True)
    return {
        "apps": apps,
        "processes": norm_procs,
        "memTotalBytes": mem_info["totalBytes"],
        "memUsedBytes": mem_info["usedBytes"],
    }


def parse_desktop_entry(path):
    """Parse key=value pairs from the [Desktop Entry] section only."""
    data = {}
    in_section = False
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            for raw_line in f:
                line = raw_line.strip()
                if not line or line.startswith("#"):
                    continue
                if line.startswith("[") and line.endswith("]"):
                    in_section = (line == "[Desktop Entry]")
                    continue
                if in_section and "=" in line:
                    k, v = line.split("=", 1)
                    data[k.strip()] = v.strip()
    except OSError:
        return None
    return data


def _desktop_bool(val, default=False):
    if val is None or val == "":
        return default
    return str(val).strip().lower() in ("true", "1", "yes")


def _clean_desktop_exec(cmd):
    if not cmd:
        return ""
    # Strip field codes (%u, %U, %f, %F, etc.)
    return re.sub(r"\s+%[a-zA-Z]", "", cmd).strip()


def _exec_basename(cmd):
    cleaned = _clean_desktop_exec(cmd)
    if not cleaned:
        return ""
    tok = cleaned.split()[0].strip("\"'")
    return os.path.basename(tok)


def _read_systemd_unit_meta(unit_name):
    search_dirs = [
        os.path.expanduser("~/.config/systemd/user"),
        "/etc/systemd/user",
        "/usr/lib/systemd/user",
    ]
    desc = ""
    wanted_by = set()
    exec_start = ""
    for d in search_dirs:
        p = os.path.join(d, unit_name)
        if not os.path.isfile(p):
            continue
        try:
            with open(p, "r", encoding="utf-8", errors="replace") as f:
                for raw in f:
                    line = raw.strip()
                    if not line or line.startswith("#") or line.startswith(";"):
                        continue
                    if line.startswith("Description=") and not desc:
                        desc = line.split("=", 1)[1].strip()
                    elif line.startswith("ExecStart=") and not exec_start:
                        exec_start = line.split("=", 1)[1].strip()
                    elif line.startswith("WantedBy="):
                        for tok in line.split("=", 1)[1].split():
                            wanted_by.add(tok.strip())
            break
        except OSError:
            continue
    return desc, wanted_by, exec_start


def _startup_service_icon(unit_name):
    low = unit_name.lower()
    if low.startswith("superwhisper"):
        return "superwhisper"
    if low.startswith("warp-taskbar"):
        return "com.cloudflare.WarpTaskbar"
    if low.startswith("omarchy-fcitx5"):
        return "org.fcitx.Fcitx5"
    if low.startswith("voxtype"):
        return "voxtype"
    if low.startswith("bt-agent"):
        return "bluetooth"
    if low.startswith("pipewire") or low.startswith("wireplumber"):
        return "pipewire"
    if low.startswith("omarchy-sleep-lock"):
        return "omarchy-sleep-lock"
    if low.startswith("omarchy-crash-watch"):
        return "omarchy-crash-watch"
    if low.startswith("omarchy-migrate-notify"):
        return "omarchy-migrate-notify"
    if low.startswith("omarchy-clock-resync"):
        return "omarchy-clock-resync"
    if low.startswith("omarchy-recover-internal-monitor"):
        return "omarchy-monitor"
    if low.startswith("foot-server"):
        return "foot"
    if low.startswith("hyprsunset"):
        return "hyprsunset"
    if low.startswith("gpu-screen-recorder"):
        return "gpu-screen-recorder"
    return os.path.splitext(unit_name)[0]


def get_systemd_startup_entries():
    if not shutil.which("systemctl"):
        return []
    login_targets = {"graphical-session.target", "graphical-session-pre.target", "default.target"}
    # Keep track of enabled symlinks inside user wants dirs too
    user_wants = set()
    user_sd_dir = os.path.expanduser("~/.config/systemd/user")
    for t in ("graphical-session.target.wants", "graphical-session-pre.target.wants", "default.target.wants", "timers.target.wants"):
        td = os.path.join(user_sd_dir, t)
        if os.path.isdir(td):
            try:
                for fn in os.listdir(td):
                    user_wants.add(fn)
            except OSError:
                pass

    try:
        out = subprocess.check_output(
            ["systemctl", "--user", "list-unit-files", "--type=service,timer", "--no-legend", "--no-pager"],
            text=True, stderr=subprocess.DEVNULL, timeout=1.5
        )
    except Exception:
        return []

    app_prefixes = ("superwhisper", "warp-taskbar", "voxtype", "hyprsunset", "gpu-screen-recorder", "foot-server", "mpris-proxy", "fumon")
    core_skip = {"dbus-broker.service", "systemd-tmpfiles-setup.service", "systemd-tmpfiles-clean.timer", "xdg-desktop-portal-rewrite-launchers.service"}

    items = []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        unit, state = parts[0], parts[1]
        if "@" in unit or unit in core_skip:
            continue
        if not re.match(r"^[A-Za-z0-9._-]+\.(service|timer)$", unit):
            continue
        if state not in ("enabled", "disabled"):
            continue
        desc, wanted_by, exec_start = _read_systemd_unit_meta(unit)
        is_enabled = (state == "enabled") or (unit in user_wants)
        is_app = any(unit.lower().startswith(p) for p in app_prefixes)
        if not is_enabled and not (wanted_by & login_targets) and not is_app:
            continue
        # Nice display name
        base = re.sub(r"\.(service|timer)$", "", unit)
        if base == "warp-taskbar":
            display_name = "Cloudflare WARP"
        elif base == "superwhisper":
            display_name = "Superwhisper"
        elif base == "omarchy-fcitx5":
            display_name = "Fcitx 5 (service)"
        else:
            display_name = base
        scope = "user" if is_app else "service"
        if scope != "user":
            continue
        items.append({
            "id": unit,
            "source": "systemd",
            "name": display_name,
            "exec": exec_start or unit,
            "icon": _startup_service_icon(unit),
            "enabled": is_enabled,
            "scope": scope,
            "hasUserOverride": is_enabled,
            "description": desc or unit,
        })
    return items


def get_startup_entries():
    user_dir = os.path.expanduser("~/.config/autostart")
    sys_dir = "/etc/xdg/autostart"
    names = set()
    if os.path.isdir(sys_dir):
        for fn in os.listdir(sys_dir):
            if fn.endswith(".desktop"):
                names.add(fn)
    if os.path.isdir(user_dir):
        for fn in os.listdir(user_dir):
            if fn.endswith(".desktop"):
                names.add(fn)

    items = []
    for fn in sorted(names):
        if not re.match(r"^[A-Za-z0-9._-]+\.desktop$", fn):
            continue
        sys_path = os.path.join(sys_dir, fn)
        user_path = os.path.join(user_dir, fn)
        has_sys = os.path.isfile(sys_path)
        has_user = os.path.isfile(user_path) or os.path.islink(user_path)

        base = parse_desktop_entry(sys_path) if has_sys else {}
        if base is None:
            base = {}
        over = parse_desktop_entry(user_path) if has_user else {}
        if over is None:
            over = {}

        merged = dict(base)
        merged.update(over)

        hidden = _desktop_bool(merged.get("Hidden"), False)
        gnome_enabled = _desktop_bool(merged.get("X-GNOME-Autostart-enabled"), True)
        enabled = (not hidden) and gnome_enabled

        display_name = merged.get("Name") or os.path.splitext(fn)[0]
        exec_cmd = _clean_desktop_exec(merged.get("Exec", ""))
        icon = merged.get("Icon", "") or _exec_basename(exec_cmd) or os.path.splitext(fn)[0]
        scope = "user" if (has_user and not has_sys) else "system"
        if scope != "user":
            continue
        desc = merged.get("Comment", "")

        items.append({
            "id": fn,
            "source": "xdg",
            "name": display_name,
            "exec": exec_cmd,
            "icon": icon,
            "enabled": enabled,
            "scope": scope,
            "hasUserOverride": has_user,
            "description": desc,
        })

    items.extend(get_systemd_startup_entries())

    scope_rank = {"user": 0, "service": 1, "system": 2}
    items.sort(key=lambda x: (0 if x["enabled"] else 1, scope_rank.get(x["scope"], 3), x["name"].lower()))
    return items


def _write_desktop_flags(path, enabled):
    """Update Hidden and X-GNOME-Autostart-enabled in [Desktop Entry] preserving other lines."""
    target = os.path.realpath(path) if os.path.islink(path) else path
    lines = []
    if os.path.isfile(target):
        with open(target, "r", encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()

    hidden_val = "false" if enabled else "true"
    gnome_val = "true" if enabled else "false"

    out = []
    in_section = False
    found_section = False
    wrote_hidden = False
    wrote_gnome = False

    def flush_missing():
        nonlocal wrote_hidden, wrote_gnome
        if not wrote_hidden:
            out.append(f"Hidden={hidden_val}")
            wrote_hidden = True
        if not wrote_gnome:
            out.append(f"X-GNOME-Autostart-enabled={gnome_val}")
            wrote_gnome = True

    for line in lines:
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if in_section:
                flush_missing()
            in_section = (stripped == "[Desktop Entry]")
            if in_section:
                found_section = True
            out.append(line)
            continue
        if in_section:
            if re.match(r"^\s*Hidden\s*=", line, re.IGNORECASE):
                out.append(f"Hidden={hidden_val}")
                wrote_hidden = True
                continue
            if re.match(r"^\s*X-GNOME-Autostart-enabled\s*=", line, re.IGNORECASE):
                out.append(f"X-GNOME-Autostart-enabled={gnome_val}")
                wrote_gnome = True
                continue
        out.append(line)

    if in_section:
        flush_missing()
    elif not found_section:
        out = ["[Desktop Entry]", f"Hidden={hidden_val}", f"X-GNOME-Autostart-enabled={gnome_val}"]

    parent = os.path.dirname(target)
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(target, "w", encoding="utf-8") as f:
        f.write("\n".join(out).rstrip("\n") + "\n")


def toggle_startup_entry(entry_id, enable):
    if entry_id and re.match(r"^[A-Za-z0-9._-]+\.(service|timer)$", entry_id):
        if not shutil.which("systemctl"):
            return False, "systemctl not available"
        cmd = ["systemctl", "--user", "enable" if enable else "disable", entry_id]
        try:
            subprocess.check_output(cmd, text=True, stderr=subprocess.STDOUT, timeout=3.0)
            return True, ""
        except subprocess.CalledProcessError as e:
            return False, (e.output or "systemctl failed").strip().splitlines()[0]
        except Exception as e:
            return False, str(e)

    if not entry_id or not re.match(r"^[A-Za-z0-9._-]+\.desktop$", entry_id):
        return False, "Invalid startup entry name"
    user_dir = os.path.expanduser("~/.config/autostart")
    sys_dir = "/etc/xdg/autostart"
    user_path = os.path.join(user_dir, entry_id)
    sys_path = os.path.join(sys_dir, entry_id)
    has_sys = os.path.isfile(sys_path)
    has_user = os.path.isfile(user_path) or os.path.islink(user_path)

    if not has_sys and not has_user:
        return False, "Startup entry not found"

    try:
        os.makedirs(user_dir, exist_ok=True)
        if has_user:
            # If this is just a minimal stub overriding a system entry and we're enabling it,
            # remove the stub override cleanly; otherwise update the flags in place
            # (resolving symlinks so dotfiles-managed files stay symlinked).
            if has_sys and not os.path.islink(user_path):
                data = parse_desktop_entry(user_path) or {}
                if enable and "Name" not in data and "Exec" not in data:
                    os.remove(user_path)
                else:
                    _write_desktop_flags(user_path, enable)
            else:
                _write_desktop_flags(user_path, enable)
        else:
            # System entry with no user override yet
            if not enable:
                _write_desktop_flags(user_path, False)
        return True, ""
    except OSError as e:
        return False, str(e)


if MODE == "--startup":
    print(json.dumps({"items": get_startup_entries()}, separators=(",", ":")))
    sys.exit(0)

if MODE == "--toggle-startup":
    fname = sys.argv[2] if len(sys.argv) > 2 else ""
    action = (sys.argv[3] if len(sys.argv) > 3 else "").lower()
    ok, err = toggle_startup_entry(fname, action == "enable")
    print(json.dumps({"ok": ok, "error": err, "items": get_startup_entries()}, separators=(",", ":")))
    sys.exit(0 if ok else 1)

if MODE == "--tasks":
    total_jiffies, idle_jiffies = get_total_cpu_jiffies()
    tasks_data = get_tasks_payload(total_jiffies, get_memory_metrics())
    tasks_data["cpuTotal"] = total_jiffies
    tasks_data["cpuIdle"] = idle_jiffies
    print(json.dumps(tasks_data, separators=(",", ":")))
    sys.exit(0)

static_info = get_static_info()
cpu = get_cpu_metrics(static_info)
mem = get_memory_metrics()

uptime_raw = read_text("/proc/uptime").split()
uptime_sec = int(float(uptime_raw[0])) if uptime_raw else 0

payload = {
    "hostname": static_info["hostname"],
    "omarchyVersion": static_info["omarchyVersion"],
    "uptimeSec": uptime_sec,
    "cpu": cpu,
    "memory": mem,
    "storage": get_storage_metrics(),
    "gpu": get_gpu_metrics(),
    "thermals": get_thermal_metrics(),
    "network": get_network_metrics(),
    "processes": get_processes(cpu["totalJiffies"]),
}
print(json.dumps(payload, separators=(",", ":")))
PYEOF
