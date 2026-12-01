#!/bin/sh
# PR #27037 - NCT7802 temperature inputs
mkdir -p /tmp/tester
{
  echo "=== hwmon ==="
  for d in /sys/class/hwmon/hwmon*; do
    echo "== $d $(cat "$d/name" 2>/dev/null)"
    for f in "$d"/temp*_input "$d"/temp*_fault "$d"/fan1_input "$d"/pwm1_enable; do
      [ -f "$f" ] && echo "$(basename "$f")=$(cat "$f" 2>/dev/null)"
    done
  done
} > /tmp/tester/27037.txt
cat /tmp/tester/27037.txt
