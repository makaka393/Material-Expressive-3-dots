#!/usr/bin/env python3
"""aula-color.py RRGGBB — статический цвет подсветки Aula F108 Pro по проводу (USB 0c45:800a).

Протокол — из github.com/parsiya/f108-pro (feature reports по 64 байта на интерфейс 3). Сама утилита не годится:
она через gousb вызывает libusb_set_configuration, и тот снимает драйвер usbhid со всех интерфейсов, а возвращает
только на 3-й — клавиатура переставала печатать до переподключения (2026-11-19). Здесь драйвер снимается только
с интерфейса 3 (служебный, печать — 0 и 1) и сразу возвращается. Доступ — правило udev/70-aula-f108.rules."""
import ctypes
import sys
import time

VID, PID, IFACE = 0x0C45, 0x800A, 3
SET, GET = (0x21, 0x09), (0xA1, 0x01)          # SET_REPORT / GET_REPORT, класс HID, получатель — интерфейс
FEATURE = 0x0300
DELAY = 0.035

usb = ctypes.CDLL("libusb-1.0.so.0")
usb.libusb_open_device_with_vid_pid.restype = ctypes.c_void_p
usb.libusb_open_device_with_vid_pid.argtypes = [ctypes.c_void_p, ctypes.c_uint16, ctypes.c_uint16]
for f in ("libusb_kernel_driver_active", "libusb_detach_kernel_driver", "libusb_attach_kernel_driver",
          "libusb_claim_interface", "libusb_release_interface"):
    getattr(usb, f).argtypes = [ctypes.c_void_p, ctypes.c_int]
usb.libusb_control_transfer.argtypes = [ctypes.c_void_p, ctypes.c_uint8, ctypes.c_uint8, ctypes.c_uint16,
                                        ctypes.c_uint16, ctypes.c_char_p, ctypes.c_uint16, ctypes.c_uint]
usb.libusb_close.argtypes = [ctypes.c_void_p]


def report(h, payload, readback):
    buf = ctypes.create_string_buffer(bytes(payload).ljust(64, b"\0"), 64)
    if usb.libusb_control_transfer(h, *SET, FEATURE, IFACE, buf, 64, 1000) < 0:
        raise OSError("SET_REPORT не прошёл")
    time.sleep(DELAY)
    if readback:
        usb.libusb_control_transfer(h, *GET, FEATURE, IFACE, ctypes.create_string_buffer(64), 64, 1000)
        time.sleep(DELAY)


def main():
    hexc = sys.argv[1].lstrip("#")
    r, g, b = (int(hexc[i:i + 2], 16) for i in (0, 2, 4))
    if usb.libusb_init(None) != 0:
        sys.exit("libusb не запустился")
    h = usb.libusb_open_device_with_vid_pid(None, VID, PID)
    if not h:
        sys.exit("клавиатура по проводу не найдена (или нет доступа — udev/70-aula-f108.rules)")
    detached = usb.libusb_kernel_driver_active(h, IFACE) == 1 and usb.libusb_detach_kernel_driver(h, IFACE) == 0
    try:
        if usb.libusb_claim_interface(h, IFACE) != 0:
            sys.exit("интерфейс 3 занят")
        try:
            report(h, [0x04, 0x18], True)                                  # начать
            report(h, [0x04, 0x13, 0, 0, 0, 0, 0, 0, 0x01], True)          # подсветка
            data = [0] * 16
            data[0], data[1], data[2], data[3] = 1, r, g, b                # статический, цвет
            data[9], data[10], data[11] = 5, 0, 0                          # яркость 5 (макс.), скорость, направление
            data[14], data[15] = 0x55, 0xAA
            report(h, data, False)
            report(h, [0x04, 0x02], True)                                  # применить
            report(h, [0x04, 0xF0], False)                                 # закончить
        finally:
            usb.libusb_release_interface(h, IFACE)
    finally:
        if detached:
            usb.libusb_attach_kernel_driver(h, IFACE)
        usb.libusb_close(h)
    print("ok")


main()
