# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 Jeff Caldwell
# A small Linux in which WowCube's uploader runs. The uploader is not part of this image: cube-install mounts it.
FROM --platform=linux/amd64 ubuntu:22.04
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends gcc libc6-dev libsystemd0 libstdc++6 libbluetooth-dev >/dev/null \
 && rm -rf /var/lib/apt/lists/*
COPY btshim.c /src/
RUN gcc -O2 -Wall -shared -fPIC -Wl,-soname,libbluetooth.so.3 -o /usr/local/lib/libbluetooth.so.3 /src/btshim.c -ldl && ldconfig
ENV LD_PRELOAD=/usr/local/lib/libbluetooth.so.3 LD_LIBRARY_PATH=/usr/local/lib
