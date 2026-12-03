# lava-dtb-experiment

Throw-away repository. It only serves two device tree files to a LAVA job:

- `B-fkms.dtb`: `bcm2711-rpi-4-b.dtb` + `vc4-fkms-v3d-pi4.dtbo`
- `C-kms-cma256.dtb`: `bcm2711-rpi-4-b.dtb` + `vc4-kms-v3d-pi4.dtbo`, CMA pool set to 256 MiB

Both are built with `fdtoverlay` from the public AGL vimba 22.0.1 release files
(https://download.automotivelinux.org/AGL/release/vimba/22.0.1/raspberrypi4/deploy/images/raspberrypi4-64/).
Delete this repository once the test is done.
