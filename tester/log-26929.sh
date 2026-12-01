#!/bin/sh
# PR #26929 - fan init script / hwmon lookup
mkdir -p /tmp/tester
{
  echo "=== hwmon names ==="
  for d in /sys/class/hwmon/hwmon*; do echo "$d $(cat "$d/name" 2>/dev/null)"; done
  H=$(for d in /sys/class/hwmon/hwmon*; do
        [ "$(cat "$d/name" 2>/dev/null)" = nct7802 ] && echo "$d"
      done)
  echo "nct7802=$H"
  [ -n "$H" ] && {
    echo "pwm1_enable=$(cat "$H/pwm1_enable" 2>/dev/null)"
    echo "fan1_input=$(cat "$H/fan1_input" 2>/dev/null)"
  }
  echo "=== airoha_fan log ==="; logread | grep -i airoha_fan
} > /tmp/tester/26929.txt
cat /tmp/tester/26929.txt
