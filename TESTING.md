# Тестовая сборка Gemtek XR1710G / W1700K

Свежий `openwrt/main` + три PR: **[#27056](https://github.com/openwrt/openwrt/pull/27056)** (factory/DSD/EEPROM),
**[#27037](https://github.com/openwrt/openwrt/pull/27037)** (temp2), **[#26929](https://github.com/openwrt/openwrt/pull/26929)** (вентилятор).
Релиз: `xr1710g-main-test-3pr-1`. Это **тестовая** прошивка, не официальный релиз.
Образы есть для XR1710G и W1700K — тестируйте свою плату, вторую не трогайте.

## Перед началом

1. Скачайте из релиза `*-squashfs-sysupgrade.itb`, `*-initramfs-recovery.itb`, `sha256sums`.
   Chainloader (`*-chainload-uboot.itb`) нужен **только** при установке со стока.
2. Проверьте суммы: `sha256sum -c sha256sums` (в Windows `certutil -hashfile <файл> SHA256`).
3. Запишите серийник и MAC с наклейки. Сфотографируйте наклейку.
4. **UART желателен** (115200 8N1; у XR1710G разъём у винта: TX, GND, VCC, N/C, RX, 3.3 В):
   без него не увидите сообщения `factory: ...` во время прошивки. Включите запись лога терминала в файл.
5. Если прошивка не поднялась: TFTP-сервер на `192.168.1.254`, в нём `*-initramfs-recovery.itb`;
   включить роутер, нажать reset через 1–2 с и держать ~15–20 с до синего светодиода;
   recovery доступен на `192.168.1.1`. **Не шейте это поверх раскладки «full UBI» (naoki66).**

## Что делать

**A. «До»:** прошейте официальный snapshot с
https://downloads.openwrt.org/snapshots/targets/airoha/an7581/ (`r38665-43276866f7`),
запустите блок «Логи» ниже, сохраните архив на ПК. Запишите `temp2_input=127875`,
`temp2_fault=1` — это эталон для #27037.

**B. «После»:** прошейте тестовый образ:
`sysupgrade -n -v /tmp/<test>.itb`, **с подключённым UART**. Сохраните весь вывод консоли.
Запустите тот же блок «Логи», сравните с «до».

## Что смотреть (по PR)

| PR | Ожидаемый результат |
|---|---|
| **#27056** | В UART при прошивке: `factory: rebuilt from DSD at 0x... and EEPROM at 0x...`. Том `factory` есть, `static`, 64 KiB. MAC WAN/LAN совпадают с наклейкой (случайных нет). В `dmesg` нет `eeprom load fail`. Wi-Fi поднимается, клиент подключается. Плохие строки: `does not match`, `DSD/EEPROM candidates`, `incomplete EEPROM read`, `no free eraseblock`, `rebuilt volume does not match` — сообщите о них. |
| **#27037** | `temp2_input` и `temp2_fault` исчезли и не вернулись после ребута; `temp1`/`temp4` показывают температуру; `pwm1_enable=2` (auto), вентилятор работает как прежде. |
| **#26929** | `logread \| grep -i airoha_fan` пусто; `pwm1_enable=2`. Уточните номер hwmon: `for d in /sys/class/hwmon/hwmon*; do echo "$d $(cat $d/name)"; done` — `nct7802` может быть `hwmon2` или `hwmon5`, скрипт должен находить его по имени в обоих случаях. |

**Дополнительно (только с UART, для смелых):** удалить том `ubirmvol /dev/ubi0 -n factory`
и сразу, без перезагрузки, повторно прошить тем же тестовым `.itb` — том должен создаться
заново, MAC и Wi-Fi останутся корректными.

## Логи (одинаково до и после)

```sh
mkdir -p /tmp/test
{
 date -u; cat /tmp/sysinfo/board_name; cat /etc/openwrt_release; uname -a
 cat /proc/mtd; ubinfo -a; ubinfo -d 0 -N factory
 ip -br link; iw dev
 for d in /sys/class/hwmon/hwmon*; do
   echo "== $d $(cat $d/name 2>/dev/null)"
   for f in $d/temp*_input $d/temp*_fault $d/pwm1* $d/fan1_input; do
     [ -f "$f" ] && echo "$(basename $f)=$(cat $f 2>/dev/null)"
   done
 done
 dmesg | grep -iE 'mt7996|eeprom|error|fail'
 logread | grep -iE 'airoha_fan|factory|error'
} > /tmp/test/report.txt
tar -C /tmp -czf /tmp/test.tgz test
```

Приложите: `test.tgz` «до», `test.tgz` «после», лог UART во время sysupgrade, фото наклейки.
**вырежьте** из логов PPPoE-логин/пароль; серийник и MAC оставьте — они нужны для диагностики.

## Комментарий в PR

Пишите в тот PR, который проверяли; заголовок один, блоки — свои. Шаблон (английский):

```
Tested on <XR1710G / W1700K>, serial <...>, image xr1710g-main-test-3pr-1,
commit <sha>. Baseline: official snapshot r38665-43276866f7, sysupgrade -n
with serial console attached.

#27056: factory <rebuilt at 0x... / not rebuilt>, ubinfo: <paste>,
WAN/LAN MAC match DSD/sticker: yes/no, eeprom load fail: none/present,
WiFi client: pass/fail. Removal + re-flash test: pass/not tested.

#27037: temp2 before <...>, after <absent>, after reboot <absent>,
temp1=<...> temp4=<...>, pwm1_enable=2, fan RPM before/after <...>.

#26929: nct7802 was hwmon<N>, logread clean, pwm1_enable=2,
curve rewrite test: pass/not tested.

Result: PASS/FAIL. Logs: <link>. Second board: not tested.
```

В форуме можно тот же текст целиком или коротко: «борд / образ / до / после / PASS-FAIL / логи».
