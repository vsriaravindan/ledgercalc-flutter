#!/usr/bin/env bash
# Boot a virtual X display for screenshotting the Linux desktop build.
export DISPLAY=:97
if [ ! -e /tmp/.X11-unix/X97 ]; then
  Xvfb :97 -screen 0 460x1000x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 &
  sleep 2
fi
