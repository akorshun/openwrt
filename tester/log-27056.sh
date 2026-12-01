#!/bin/sh
# PR #27056 - factory / MAC / Wi-Fi
mkdir -p /tmp/tester
{
  echo "=== system ==="; cat /etc/openwrt_release; uname -a
  echo "=== factory ==="; ubinfo -d 0 -N factory
  echo "=== mac ==="; ip -br link
  echo "=== wifi/eeprom ==="; dmesg | grep -iE 'mt7996|eeprom|fail'
  echo "=== log ==="; logread | grep -i factory
} > /tmp/tester/27056.txt
cat /tmp/tester/27056.txt
