#!/usr/bin/env -S PYTHONPATH=../../../tools/extract-utils python3
#
# SPDX-FileCopyrightText: 2024 The LineageOS Project
# SPDX-License-Identifier: Apache-2.0
#

import os
import struct

from extract_utils.fixups_blob import (
    BlobFixupCtx,
    blob_fixup,
    blob_fixups_user_type,
)
from extract_utils.fixups_lib import (
    lib_fixups,
    lib_fixups_user_type,
)
from extract_utils.main import (
    ExtractUtils,
    ExtractUtilsModule,
)


namespace_imports = [
    'device/realme/even',
    'hardware/mediatek',
    'hardware/mediatek/libmtkperf_client',
    'hardware/oplus',
]


def lib_fixup_vendor_suffix(lib: str, partition: str, *args, **kwargs):
    return f'{lib}_{partition}' if partition == 'vendor' else None


def lib_fixup_odm_suffix(lib: str, partition: str, *args, **kwargs):
    return f'{lib}_{partition}' if partition == 'odm' else None


lib_fixups: lib_fixups_user_type = {
    **lib_fixups,
    (
        'vendor.mediatek.hardware.videotelephony@1.0',
        'liboplus_platform_hwi.so',
        'vendor.oplus.hardware.radio-V1-ndk_platform.so',
        'libremosaic_wrapper',
        'libremosaiclib',
    ): lib_fixup_vendor_suffix,
    (
        'vendor.oplus.hardware.biometrics.fingerprint@2.1',
        'libhwm-oplus',
        'vendor.oplus.hardware.commondcs@1.0',
        'vendor.oplus.hardware.performance@1.0',
    ): lib_fixup_odm_suffix,
    (
        'libmnl',
        'libmnl-mtk',
    ): lambda lib, *args: 'libmnl-mtk',
}


def fix_audio_hal(ctx: BlobFixupCtx):
    ctx.binary.replace_needed('libalsautils.so', 'libalsautils-v31.so')
    # Fix HAL module tag from Mediatek custom "TMWH" to standard HARDWARE_MODULE_TAG "TWMH"
    # Without this, hw_get_module_by_class() rejects the module on Android 15+ libhardware
    ctx.binary.replace_hex(b'\x54\x4d\x57\x48', b'\x54\x57\x4d\x48')


def ensure_needed(ctx: BlobFixupCtx, dep: str):
    if dep not in ctx.binary.get_needed():
        ctx.binary.add_needed(dep)


def fix_pq_impl(ctx: BlobFixupCtx):
    ctx.binary.replace_needed('libutils.so', 'libutils-v32.so')
    ctx.binary.replace_needed('libsensorndkbridge.so', 'android.hardware.sensors@1.0-convert-shared.so')
    ctx.binary.replace_needed('libtinyxml2.so', 'libtinyxml2-v34.so')

    # Create symlink so libpq_cust.so resolves to libpq_cust_base.so
    blob_dir = os.path.dirname(ctx.blob_path)
    for rel in ('../../libpq_cust.so', '../../../lib/libpq_cust.so'):
        dst = os.path.normpath(os.path.join(blob_dir, rel))
        if os.path.lexists(dst):
            os.remove(dst)
        os.symlink('libpq_cust_base.so', dst)

    # Patch threadLoop to init PQInput/PQOutput when table-loads fail
    with open(ctx.blob_path, 'r+b') as f:
        f.seek(0x3873c)
        f.write(
            struct.pack(
                '<IIIIIII',
                0x9140A279,  # add x25, x19, #0x28, lsl #12
                0x913FE339,  # add x25, x25, #0xff8
                0x1011F0E0,  # adr x0, 5c560
                0xA9088320,  # stp x0, x0, [x25, #0x88]
                0x2A1F03E1,  # mov w1, wzr
                0x5280C402,  # mov w2, #0x620
                0x94007023,  # bl memset
            )
        )

        # Extend BSS: p_memsz at ELF program header
        f.seek(0)
        hdr = f.read(64)
        e_phoff = struct.unpack('<Q', hdr[32:40])[0]
        e_phentsize = struct.unpack('<H', hdr[54:56])[0]
        e_phnum = struct.unpack('<H', hdr[56:58])[0]
        for i in range(e_phnum):
            off = e_phoff + i * e_phentsize
            f.seek(off)
            ph = f.read(56)
            p_type = struct.unpack('<I', ph[0:4])[0]
            p_vaddr = struct.unpack('<Q', ph[16:24])[0]
            if p_type == 1 and p_vaddr == 0x5BFE8:
                f.seek(off + 40)
                f.write(struct.pack('<Q', 0xB98))
                break


def fix_sensorndkbridge(ctx: BlobFixupCtx):
    ctx.binary.replace_needed('libsensorndkbridge.so', 'android.hardware.sensors@1.0-convert-shared.so')


blob_fixups: blob_fixups_user_type = {
    (
        'vendor/lib/hw/audio.usb.default.so',
        'vendor/lib64/hw/audio.usb.default.so',
        'vendor/lib/hw/audio.primary.mt6768.so',
        'vendor/lib64/hw/audio.primary.mt6768.so',
    ): blob_fixup().call(fix_audio_hal),
    (
        'vendor/lib/libnvram.so',
        'vendor/lib64/libnvram.so',
        'vendor/lib/libsysenv.so',
        'vendor/lib64/libsysenv.so',
        'odm/bin/hw/vendor.oplus.hardware.charger@1.0-service',
        'vendor/bin/hw/android.hardware.neuralnetworks@1.3-service-mtk-neuron',
        'vendor/bin/hw/android.hardware.sensors@2.0-service.multihal-mediatek',
    ): blob_fixup().call(ensure_needed, 'libbase_shim.so'),
    'vendor/lib64/hw/android.hardware.camera.provider@2.6-impl-mediatek.so': blob_fixup()
        .replace_needed('libutils.so', 'libutils-v32.so')
        .call(ensure_needed, 'libcamera_metadata_shim.so'),
    'vendor/lib64/hw/vendor.mediatek.hardware.pq@2.15-impl.so': blob_fixup()
        .call(fix_pq_impl),
    'vendor/etc/init/android.hardware.bluetooth@1.1-service-mediatek.rc': blob_fixup()
        .regex_replace(r'.*vts.*\n?', ''),
    'vendor/lib64/libmtkcam_featurepolicy.so': blob_fixup()
        .binary_regex_replace(b'\x34\xe8\x87\x40\xb9', b'\x34\x28\x02\x80\x52'),
    'vendor/etc/init/android.hardware.neuralnetworks@1.3-service-mtk-neuron.rc': blob_fixup()
        .regex_replace(r'\bstart\b', 'enable'),
    (
        'vendor/bin/hw/android.hardware.media.c2@1.2-mediatek',
        'vendor/bin/hw/android.hardware.media.c2@1.2-mediatek-64b',
    ): blob_fixup()
        .add_needed('libstagefright_foundation-v33.so')
        .replace_needed('libavservices_minijail_vendor.so', 'libavservices_minijail.so'),
    (
        'system/lib64/libem_support_jni.so',
        'system_ext/lib64/libem_support_jni.so',
        'lib/libem_support_jni.so',
        'lib64/libem_support_jni.so',
    ): blob_fixup()
        .add_needed('libjni_shim.so'),
    'vendor/lib64/hw/android.hardware.thermal@2.0-impl.so': blob_fixup()
        .replace_needed('libutils.so', 'libutils-v32.so'),
    'system_ext/lib64/libsource.so': blob_fixup()
        .call(ensure_needed, 'libshim_ui.so'),
    (
        'vendor/lib/libmtkcam_stdutils.so',
        'vendor/lib64/libmtkcam_stdutils.so',
    ): blob_fixup()
        .replace_needed('libutils.so', 'libutils-v32.so'),
    (
        'vendor/lib/libaalservice.so',
        'vendor/lib64/libaalservice.so',
        'vendor/lib/libcam.utils.sensorprovider.so',
        'vendor/lib64/libcam.utils.sensorprovider.so',
        'vendor/lib/hw/android.hardware.sensors@2.X-subhal-mediatek.so',
        'vendor/lib64/hw/android.hardware.sensors@2.X-subhal-mediatek.so',
    ): blob_fixup().call(fix_sensorndkbridge),
    'vendor/bin/mnld': blob_fixup()
        .call(fix_sensorndkbridge)
        .replace_needed('libmnl.so', 'libmnl-mtk.so'),
    (
        'vendor/lib64/libSQLiteModule_VER_ALL.so',
        'vendor/lib64/lib3a.flash.so',
    ): blob_fixup().call(ensure_needed, 'liblog.so'),
    'vendor/lib64/libmnl-mtk.so': blob_fixup()
        .call(ensure_needed, 'libcutils.so'),
    'vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service': blob_fixup()
        .replace_needed('android.hardware.power-V2-ndk_platform.so', 'android.hardware.power-V2-ndk.so'),
    'vendor/lib64/hw/hwcomposer.mt6768.so': blob_fixup()
        .call(ensure_needed, 'libprocessgroup_shim.so'),
    (
        'vendor/bin/hw/android.hardware.gnss-service.mediatek',
        'vendor/lib64/hw/android.hardware.gnss-impl-mediatek.so',
    ): blob_fixup()
        .replace_needed('android.hardware.gnss-V1-ndk_platform.so', 'android.hardware.gnss-V1-ndk.so'),
    'vendor/bin/hw/mtkfusionrild': blob_fixup()
        .add_needed('libutils-v32.so'),
}  # fmt: skip

module = ExtractUtilsModule(
    'even',
    'realme',
    blob_fixups=blob_fixups,
    lib_fixups=lib_fixups,
    namespace_imports=namespace_imports,
    check_elf=True,
)

if __name__ == '__main__':
    utils = ExtractUtils.device(module)
    utils.run()
