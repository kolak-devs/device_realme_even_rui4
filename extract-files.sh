#!/bin/bash
#
# Copyright (C) 2016 The CyanogenMod Project
# Copyright (C) 2017-2020 The LineageOS Project
#
# SPDX-License-Identifier: Apache-2.0
#

set -e

DEVICE=even
VENDOR=realme

# Load extract_utils and do some sanity checks
MY_DIR="${BASH_SOURCE%/*}"
if [[ ! -d "${MY_DIR}" ]]; then MY_DIR="${PWD}"; fi

ANDROID_ROOT="${MY_DIR}/../../.."

export TARGET_ENABLE_CHECKELF=true

export PATCHELF_VERSION=0_17_2

HELPER="${ANDROID_ROOT}/tools/extract-utils/extract_utils.sh"
if [ ! -f "${HELPER}" ]; then
    echo "Unable to find helper script at ${HELPER}"
    exit 1
fi
source "${HELPER}"

# Default to sanitizing the vendor folder before extraction
CLEAN_VENDOR=true

KANG=
SECTION=

while [ "${#}" -gt 0 ]; do
sed -i -E '/^[^#[:space:]]/ s|;?DISABLE_DEPS||g; /^[^#[:space:]]/ { /[.]apk/! s|([^;|[:space:]]+)(\|.*)?|\1;DISABLE_DEPS\2| }' "${MY_DIR}/proprietary-files.txt"
    case "${1}" in
        -n | --no-cleanup )
                CLEAN_VENDOR=false
                ;;
        -k | --kang )
                KANG="--kang"
                ;;
        -s | --section )
                SECTION="${2}"; shift
                CLEAN_VENDOR=false
                ;;
        * )
                SRC="${1}"
                ;;
    esac
    shift
done

function blob_fixup {
    case "$1" in
        vendor/lib*/hw/audio.usb.default.so|\
        vendor/lib*/hw/audio.primary.mt6768.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "libalsautils.so" "libalsautils-v31.so" "${2}"
            # Fix HAL module tag from Mediatek custom "TMWH" to standard HARDWARE_MODULE_TAG "TWMH"
            # Without this, hw_get_module_by_class() rejects the module on Android 15+ libhardware
            sed -i 's/\x54\x4d\x57\x48/\x54\x57\x4d\x48/g' "${2}"
            ;;
        vendor/lib*/libnvram.so|vendor/lib*/libsysenv.so|\
        odm/bin/hw/vendor.oplus.hardware.charger@1.0-service|\
        vendor/bin/hw/android.hardware.neuralnetworks@1.3-service-mtk-neuron|\
        vendor/bin/hw/android.hardware.sensors@2.0-service.multihal-mediatek)
            [ "$2" = "" ] && return 0
            grep -q "libbase_shim.so" "${2}" || "${PATCHELF}" --add-needed "libbase_shim.so" "${2}"
            ;;
        vendor/lib64/hw/android.hardware.camera.provider@2.6-impl-mediatek.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "libutils.so" "libutils-v32.so" "${2}"
            grep -q "libcamera_metadata_shim.so" "${2}" || "${PATCHELF}" --add-needed "libcamera_metadata_shim.so" "${2}"
            ;;
        vendor/lib*/hw/vendor.mediatek.hardware.pq_aidl-impl.so)
            [ "$2" = "" ] && return 0
            # Binary format-string fix: "[CRTC_%d] %s: ccorr not support\x00" (32B) ->
            # "[CRTC_%d] ccorr not support\x00\x00\x00\x00\x00" (32B) so vfprintf only parses %d
            python3 -c '
import sys
with open(sys.argv[1], "rb") as f:
    data = f.read()
old = b"[CRTC_%d] %s: ccorr not support\x00"
new = b"[CRTC_%d] ccorr not support\x00\x00\x00\x00\x00"
if old in data:
    with open(sys.argv[1], "wb") as f:
        f.write(data.replace(old, new, 1))
' "${2}"
            ;;
        vendor/etc/init/vendor.mediatek.hardware.pq_aidl-service.rc)
            [ "$2" = "" ] && return 0
            sed -i 's/service vender\./service vendor./; s|interface aidl vendor\.mediatek\.hardware\.pq_aidl-service|interface aidl vendor.mediatek.hardware.pq_aidl.IPictureQuality_AIDL/default|' "$2"
            ;;
        vendor/bin/hw/android.hardware.graphics.allocator-V2-service-mediatek|\
        vendor/lib*/hw/android.hardware.graphics.allocator-V2-mediatek.so|\
        vendor/lib*/hw/mapper.mediatek.so|\
        vendor/lib64/android.hardware.graphics.composer3-V3-ndk.so|\
        vendor/lib*/egl/libGLES_mali.so|\
        vendor/lib*/libgpud.so|\
        vendor/lib*/vendor.mediatek.hardware.pq_aidl-V2-ndk.so|\
        vendor/lib64/vendor.mediatek.hardware.pq_aidl-V4-ndk.so|\
        vendor/lib64/libmtkcam_grallocutils.so|\
        vendor/lib64/vendor.mediatek.hardware.camera.isphal-V1-ndk.so|\
        vendor/lib64/android.hardware.camera.device-V3-ndk.so|\
        vendor/lib*/libcodec2_fsr.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "android.hardware.graphics.common-V5-ndk.so" "android.hardware.graphics.common-V7-ndk.so" "${2}"
            ;;
        vendor/lib*/vendor.mediatek.hardware.pq_aidl-V7-ndk.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "android.hardware.graphics.common-V4-ndk.so" "android.hardware.graphics.common-V7-ndk.so" "${2}"
            ;;
        vendor/lib64/libmtkcam_metastore.so)
            [ "$2" = "" ] && return 0
            grep -q "libmtkcam_metastore_even_shim.so" "${2}" || "${PATCHELF}" --add-needed "libmtkcam_metastore_even_shim.so" "${2}"
            # Route dlsym() through libmtkcam_metastore_even_shim.so's mydls()
            # and clear its @LIBC version tag to VER_NDX_GLOBAL (1).
            python3 -c '
import struct, sys
p = sys.argv[1]
data = bytearray(open(p, "rb").read())
e_shoff = struct.unpack_from("<Q", data, 40)[0]
e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 58)
shdrs = [struct.unpack_from("<IIQQQQIIQQ", data, e_shoff + i * e_shentsize) for i in range(e_shnum)]
shstr_off = shdrs[e_shstrndx][4]
def get_name(off):
    return data[shstr_off + off:data.index(b"\x00", shstr_off + off)].decode()
secs = {get_name(s[0]): s for s in shdrs}
dynsym, dynstr, versym = secs[".dynsym"], secs[".dynstr"], secs.get(".gnu.version")
sym_off, sym_sz, sym_entsz, str_off = dynsym[4], dynsym[5], dynsym[9], dynstr[4]
for i in range(sym_sz // sym_entsz):
    st_name = struct.unpack_from("<I", data, sym_off + i * sym_entsz)[0]
    if data[str_off + st_name:data.index(b"\x00", str_off + st_name)] == b"dlsym":
        data[str_off + st_name:str_off + st_name + 5] = b"mydls"
        if versym:
            struct.pack_into("<H", data, versym[4] + i * 2, 1)
open(p, "wb").write(data)
' "${2}"
            ;;
        vendor/lib64/libmtkcam_featurepolicy.so)
            [ "$2" = "" ] && return 0
            # evaluateCaptureConfiguration()
            sed -i "s/\x34\xE8\x87\x40\xB9/\x34\x28\x02\x80\x52/" "$2"
            # Stub oplus*Orms* calls that block 5s waiting for missing IOsenseAidlHalReporter
            python3 -c "
with open('$2', 'r+b') as f:
    stub = b'\x00\x00\x80\x52\xc0\x03\x5f\xd6'
    for off in [0x83c70, 0x85280, 0x85730, 0x861d0, 0x869f0]:
        f.seek(off)
        f.write(stub)
"
            ;;
        vendor/lib64/libcam.hal3a.v3.so)
            [ "$2" = "" ] && return 0
            # Paramctrl::prepareHw_PerFrame_OBC_2: force OBC2 ON whenever fgRPGEnable == 0
            python3 -c "
with open('$2', 'r+b') as f:
    nop = b'\x1f\x20\x03\xd5'
    for off in [0x1b90a8, 0x1b90ac, 0x1b90b0, 0x1b90b4, 0x1b90c4, 0x1b90c8]:
        f.seek(off)
        f.write(nop)
    f.seek(0x1b90cc)
    f.write(b'\x0d\x00\x00\x14')
"
            ;;
        vendor/etc/init/android.hardware.neuralnetworks@1.3-service-mtk-neuron.rc)
            sed -i 's/start/enable/' "$2"
            ;;
        lib64/libem_support_jni.so)
            "${PATCHELF}" --add-needed "libjni_shim.so" "${2}"
            ;;
        vendor/lib64/libdpframework.so)
            # Skip LCEI_TILE_YSIZE mask abort in tile_tdr_isp_reg_to_dump (fixes >=2x video zoom crash)
            python3 -c "
with open('$2', 'r+b') as f:
    f.seek(0xecabc)
    orig = f.read(4)
    if orig == b'\x42\x2e\x00\x54':
        f.seek(0xecabc)
        f.write(b'\x1f\x20\x03\xd5')
"
            ;;
        vendor/lib64/hw/android.hardware.thermal@2.0-impl.so)
            "${PATCHELF}" --replace-needed "libutils.so" "libutils-v32.so" "${2}"
            ;;
        vendor/lib*/libmtkcam_stdutils.so)
            "${PATCHELF}" --replace-needed "libutils.so" "libutils-v32.so" "$2"
            ;;
        vendor/bin/mnld|\
        vendor/lib*/libcam.utils.sensorprovider.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "libsensorndkbridge.so" "android.hardware.sensors@1.0-convert-shared.so" "${2}"
            ;;
        vendor/lib64/libSQLiteModule_VER_ALL.so|vendor/lib64/lib3a.flash.so)
            [ "$2" = "" ] && return 0
            grep -q "liblog.so" "${2}" || "${PATCHELF_0_17_2}" --add-needed "liblog.so" "${2}"
            ;;
        vendor/lib64/libmnl-mtk.so)
            [ "$2" = "" ] && return 0
            grep -q "libcutils.so" "${2}" || "${PATCHELF}" --add-needed "libcutils.so" "${2}"
            ;;
        vendor/bin/hw/android.hardware.gnss-service.mediatek|\
        vendor/lib64/hw/android.hardware.gnss-impl-mediatek.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "android.hardware.gnss-V1-ndk_platform.so" "android.hardware.gnss-V1-ndk.so" "${2}"
            ;;
        vendor/lib64/librilfusion.so)
            [ "$2" = "" ] && return 0
            # NOP b.ne at 0x8f0f8 in rilAidlUtils::checkIfSetAllAospResponseDone(int)
            # so core Radio AIDL services register cleanly
            python3 -c '
import sys
with open(sys.argv[1], "r+b") as f:
    f.seek(0x8f0f8)
    if f.read(4) == b"\x41\x02\x00\x54":
        f.seek(0x8f0f8)
        f.write(b"\x1f\x20\x03\xd5")
' "${2}"
            ;;
    esac

    case "$1" in
        vendor/lib/librt_extamp_intf.so|\
        vendor/lib*/libpqxmlparser.so|\
        vendor/lib64/libsilkybrightnesscore.so|\
        vendor/lib*/hw/vendor.mediatek.hardware.pq_aidl-impl.so|\
        vendor/lib*/hw/audio.primary.mt6768.so|\
        vendor/lib64/hw/hwcomposer.mt6768.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "libtinyxml2.so" "libtinyxml2-v34.so" "${2}"
            ;;
        vendor/bin/mnld)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --replace-needed "libmnl.so" "libmnl-mtk.so" "${2}"
            ;;
    esac
}

if [ -z "${SRC}" ]; then
    SRC="adb"
fi

# Initialize the helper
setup_vendor "${DEVICE}" "${VENDOR}" "${ANDROID_ROOT}" false "${CLEAN_VENDOR}"

extract "${MY_DIR}/proprietary-files.txt" "${SRC}" "${KANG}" --section "${SECTION}"

bash "${MY_DIR}/setup-makefiles.sh"

sed -i -E 's|;?DISABLE_DEPS||g' "${MY_DIR}/proprietary-files.txt"