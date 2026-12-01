# Тестовая сборка Gemtek XR1710G / W1700K: main + 3 PR

**Это тестовая прошивка, не официальный релиз OpenWrt.** Она собрана из свежего
`upstream/main` (база `c120679bf19c9`) с тремя открытыми PR, наложенными поверх:

| PR | Что меняет | Файл |
|---|---|---|
| [#27056](https://github.com/openwrt/openwrt/pull/27056) | Перестройка `factory` (EEPROM + MAC), если bad-block'и NAND сдвинули DSD/EEPROM с `0x400000/0x405000` на `0x420000/0x425000` | `lib/upgrade/platform.sh` |
| [#27037](https://github.com/openwrt/openwrt/pull/27037) | Отключает неиспользуемый вход RTD2 (`temp2`) датчика NCT7802 | `an7581-gemtek-common.dtsi` |
| [#26929](https://github.com/openwrt/openwrt/pull/26929) | Скрипт вентилятора ищет NCT7802 по имени, а не по `hwmon5` | `etc/init.d/airoha_fan` |

Патчи не пересекаются по файлам. Сборка содержит образы **для двух плат**:
`gemtek_xr1710g-ubi` (Brightspeed XR1710G) и `gemtek_w1700k-ubi` (W1700K).
Если у вас только одна плата — вторую просто не трогайте и напишите в отчёте
«second board not tested».

---

## 0. Prepare — что подготовить ДО прошивки

1. **Ссылка на релиз**, откуда вы скачали сборку; запомните её тег
   (`xr1710g-main-test-3pr-1`) и commit (`git` SHA из текста релиза).
2. **Файлы из релиза:**
   - `openwrt-airoha-an7581-gemtek_xr1710g-ubi-squashfs-sysupgrade.itb` — основной образ;
   - `openwrt-airoha-an7581-gemtek_xr1710g-ubi-initramfs-recovery.itb` — аварийный образ в RAM;
   - `openwrt-airoha-an7581-gemtek_xr1710g-ubi-chainload-uboot.itb` — загрузчик (только при установке со стока!);
   - `sha256sums`, `TESTING.md`.
   Аналогичные файлы есть и для `gemtek_w1700k-ubi`.
3. **Проверка контрольных сумм на ПК:**
   ```sh
   sha256sum -c sha256sums
   ```
   (в Windows: `certutil -hashfile <файл> SHA256`).
4. **Записать «до»:** серийный номер с наклейки, MAC-адреса с наклейки/стока,
   какую прошивку и версию ядра вы используете сейчас. Серийник нужен: PR #27056
   проверяет его совпадение с DSD.
5. **UART (COM-порт, 115200 8N1).** Нужен **обязательно**, если:
   - вы ставите прошивку со стоковой прошивки (прошивка chainloader-а из vendor U-Boot);
   - вы будете проверять восстановление `factory` (удаление тома и повторный sysupgrade);
   - вы хотите видеть сообщения `factory: ...` во время sysupgrade (в `logread` они
     частично теряются, т.к. идут из stage2 в консоль).
   Для XR1710G: 5-контактный разъём возле винта корпуса, контакты от винта:
   `TX, GND, VCC, N/C, RX`, уровень **3.3 В**. Скорость: 115200, 8 data, 1 stop, no parity, no flow control.
   Включите логирование терминала в файл (`minicom -C console.log`, `PuTTY → Logging → session log`,
   `script -f console.log` в Linux) — этот лог и отдавайте в отчёте.
6. **Аварийный доступ (reset + TFTP).** Если прошивка не поднялась:
   - на ПК статический адрес `192.168.1.254/24`, запустить TFTP-сервер и положить туда
     `*-initramfs-recovery.itb`;
   - подключить ПК к LAN-порту, включить роутер, нажать reset **через 1–2 с после подачи питания**
     и держать ~15–20 с до загорания синего светодиода; картинка загрузится в RAM,
     адрес recovery — `192.168.1.1`; дальше `sysupgrade` с этого образа.
   - Если на плате уже стоит chainloader от старых сборок `xr1710g-r5..r7`, адрес TFTP-сервера у него
     `192.168.1.10`.
7. **НЕ прошейте это поверх «full UBI» раскладки** (naoki66: `bl2` + `ubi` с `0x20000`,
   заменённый загрузчик) — раскладка другая, роутер не загрузится.
8. **НЕ выключайте питание во время sysupgrade.** После прошивки со стока/рекавери
   `factory` создаётся заново — это происходит на этапе stage2 и видно в UART.

---

## Фаза A — обычный снапшот (baseline, «до»)

Цель: получить эталон для сравнения. Используйте **официальный** snapshot с
https://downloads.openwrt.org/snapshots/targets/airoha/an7581/ (на момент написания
`r38665-43276866f7`), файл `openwrt-airoha-an7581-gemtek_xr1710g-ubi-squashfs-sysupgrade.itb`.

1. Прошейтесь в него: `sysupgrade -n /tmp/<snapshot>.itb` (из уже работающего OpenWrt
   в этой же раскладке) или через веб-рекавери chainloader-а, как обычно.
2. Дождитесь загрузки, подключитесь по SSH, соберите **до-логи** (команды из раздела
   «Логи» ниже) в каталог `/tmp/testrun-before/`.
3. Отдельно запомните/сохраните:
   ```sh
   cat /etc/openwrt_release; cat /etc/os-release; uname -a
   cat /proc/mtd
   ubinfo -a; ubinfo -d 0 -n factory
   ```
   и значения датчиков/вентилятора:
   ```sh
   for d in /sys/class/hwmon/hwmon*; do echo "== $d $(cat $d/name 2>/dev/null)"; \
     for f in $d/temp*_input $d/temp*_fault $d/pwm1* $d/fan1_input; do \
       [ -f "$f" ] && echo "$(basename $f)=$(cat $f 2>/dev/null)"; done; done
   ```
   Ожидаемое «до»: `temp2_input=127875`, `temp2_fault=1` (PR #27037 это убирает).
4. Проверьте Wi-Fi: `iw dev`, `dmesg | grep -iE 'mt7996|eeprom'`, подключите клиента
   к SSID, посмотрите, что сеть работает. Запишите результат.
5. Проверьте, где лежат DSD и EEPROM в вашем экземпляре:
   ```sh
   VENDOR=$(awk '/"vendor"/ {gsub(":", "", $1); print "/dev/" $1}' /proc/mtd)
   echo "$VENDOR"
   grep -aob 'wan_mac' "$VENDOR" | head -5          # смещение в десятичном виде
   dd if="$VENDOR" bs=512 skip=$((0x405000/512)) count=1 2>/dev/null | od -An -tx1 -N16
   dd if="$VENDOR" bs=512 skip=$((0x425000/512)) count=1 2>/dev/null | od -An -tx1 -N16
   ```
   `<offset>` из `grep -aob` переведите в hex: `printf '0x%x\n' <число>`.
   `79 90` в начале — это EEPROM-магикт (в `od` он выглядит как `79 90`).
   Если DSD найден не по `0x400000`, а по `0x420000` — у вас как раз тот случай PR #27056.

**Сохраните каталог `/tmp/testrun-before/` на ПК** (`scp -r` или скачайте архивом).

---

## Фаза B — тестовая сборка («после»)

1. Залейте `sysupgrade.itb` из релиза **на ту же самую прошивку/железо**, где снимали
   baseline. С UART-логом:
   ```sh
   sysupgrade -n -v /tmp/openwrt-airoha-an7581-gemtek_xr1710g-ubi-squashfs-sysupgrade.itb
   ```
   Если вы уже на OpenWrt с другой раскладкой compat_version 2.0 (старые `xr1710g-r2..r4`):
   ```sh
   uci set system.@system[0].compat_version=1.0 && uci commit system
   ```
   перед sysupgrade.
2. **Во время прошивки смотрите UART.** Ищите строки вида:
   ```
   factory: rebuilt from DSD at 0x400000 and EEPROM at 0x405000 (WAN ..., LAN ...)
   ```
   или, для сдвинутой раскладки:
   ```
   factory: rebuilt from DSD at 0x420000 and EEPROM at 0x425000 (WAN ..., LAN ...)
   ```
   Плохие варианты (сообщите о них в отчёте, это не всегда «fail», но важно):
   `does not match, not rebuilding`, `DSD candidates:`, `EEPROM candidates:`,
   `incomplete EEPROM read`, `failed to build a complete image`,
   `cannot create the volume`, `no free eraseblock`, `rebuilt volume does not match`.
3. После загрузки соберите **после-логи** в `/tmp/testrun-after/`, сравните их с «до»:
   ```sh
   diff -u /tmp/testrun-before/report.txt /tmp/testrun-after/report.txt > /tmp/report.diff
   ```
   (многие строки отличаются просто из-за версии — это нормально; смотрите на
   «поля интереса» из разделов ниже).

---

## Что именно проверять (по PR)

### PR #27056 — factory / DSD / EEPROM

1. `ubinfo -d 0 -n factory` — том есть, тип `static`, ёмкость 64 KiB.
   На XR1710G в `factory` лежат EEPROM и MAC.
2. Хеш содержимого тома (сравните с «до»; у разных экземпляров хеш свой):
   ```sh
   N=$(ubinfo -d 0 -n factory | awk -F: '/Volume ID/{gsub(/ /,"",$2); print $2}')
   dd if=/dev/ubi0_$N bs=64k count=1 2>/dev/null | sha256sum
   ```
3. MAC-адреса: `ip -br link`; `WAN` и `LAN` должны совпадать с DSD/наклейкой,
   а не быть случайными:
   ```sh
   ip -br link
   cat /sys/class/net/wan/address; cat /sys/class/net/lan2/address
   ```
   WAN из DSD = `0x5000`, LAN = `0x6000`, Wi-Fi = `0x6001` (2.4G), `0x6002` (5G),
   `0x6003` (6G).
4. Wi-Fi: `iw dev`, `dmesg | grep -iE 'mt7996|eeprom load fail|eeprom'` —
   **не должно быть** `eeprom load fail, use default bin`; подключитесь клиентом
   к каждой изordable полос (2.4/5/6 ГГц), если есть чем.
5. **Тест восстановления (только если есть UART и вы готовы к рекавери).**
   Удалите том и сразу (без перезагрузки!) прошейтесь тем же тестовым образом:
   ```sh
   ubirmvol /dev/ubi0 -n factory
   sysupgrade -n -v /tmp/<тот же тестовый itb>
   ```
   Ожидается: в UART `factory: rebuilt from DSD at ...`, том создаётся заново
   64 KiB static, MAC и Wi-Fi остаются корректными. Если после удаления тома
   роутер ушёл в перезагрузку/рекавери — лечится TFTP-recovery из раздела 0.
   **Не делайте это на единственном роутере, если нет UART.**

### PR #27037 — `temp2`

1. Найдите hwmon NCT7802 и соберите все атрибуты:
   ```sh
   for d in /sys/class/hwmon/hwmon*; do
     echo "== $d $(cat $d/name 2>/dev/null)"
     for f in $d/temp*_input $d/temp*_fault $d/pwm1* $d/fan1_input; do
       [ -f "$f" ] && echo "$(basename $f)=$(cat $f 2>/dev/null)"
     done
   done
   ```
2. Ожидается: `temp2_input`/`temp2_fault` **отсутствуют**, `temp1_input` и
   `temp4_input` показывают реальные температуры, остальные каналы на месте.
3. Перезагрузитесь и повторите: атрибуты не должны вернуться.
4. Вентилятор: `pwm1_enable` должен быть `2` (auto); сравните `fan1_input` (RPM)
   и `pwm1_auto_point*_temp/pwm` при одинаковой нагрузке до/после. Пример из PR:
   943 RPM до, 945 RPM после.

### PR #26929 — fan init script

1. `logread | grep -i airoha_fan` — не должно быть `NCT7802 not found`,
   `failed to set the fan curve`, `failed to restore automatic control`;
   `pwm1_enable=2`.
2. Уточните номер hwmon: `for d in /sys/class/hwmon/hwmon*; do echo "$d $(cat $d/name)"; done`
   и запишите, под каким номером оказался `nct7802` (бывает `hwmon2`, бывает `hwmon5`
   — в зависимости от того, поднялся ли радиомодуль). Патч должен находить его по имени
   в обоих случаях. Если радио не поднимается — это тоже ценный тест: перезагрузитесь
   несколько раз и соберите номера.
3. Проверка, что кривая реально пишется (для продвинутых):
   ```sh
   H=$(for d in /sys/class/hwmon/hwmon*; do [ "$(cat $d/name 2>/dev/null)" = nct7802 ] && echo $d; done)
   echo 30000 > $H/pwm1_auto_point1_temp; echo 10 > $H/pwm1_auto_point1_pwm
   /etc/init.d/airoha_fan boot; echo "rc=$?"
   cat $H/pwm1_auto_point1_temp $H/pwm1_auto_point1_pwm $H/pwm1_enable
   logread | grep -i airoha_fan
   ```
   Ожидается: `40000` / `54` / `2`, `rc=0`, лог чистый.

---

## Логи — что собрать и как оформить

В обеих фазах (A и B) выполните один и тот же набор, чтобы потом можно было `diff`:

```sh
mkdir -p /tmp/testrun-after     # или /tmp/testrun-before в фазе A
{
  echo "=== DATE ==="; date -u
  echo "=== BOARD ==="; cat /tmp/sysinfo/board_name; cat /tmp/sysinfo/model
  echo "=== VERSION ==="; cat /etc/openwrt_release; cat /etc/os-release; uname -a
  echo "=== MT D ==="; cat /proc/mtd
  echo "=== UBI ==="; ubinfo -a; ubinfo -d 0 -n factory
  echo "=== NET ==="; ip -br link; ip -br addr
  echo "=== HWMON ==="
  for d in /sys/class/hwmon/hwmon*; do
    echo "== $d $(cat $d/name 2>/dev/null)"
    for f in $d/*; do [ -f "$f" ] && echo "$(basename $f)=$(cat $f 2>/dev/null)"; done
  done
  echo "=== WIFI ==="; iw dev 2>/dev/null; iw phy 2>/dev/null | head -40
  echo "=== FACTORY VENDOR ==="
  V=$(awk '/"vendor"/ {gsub(":", "", $1); print "/dev/" $1}' /proc/mtd)
  grep -aob 'wan_mac' "$V" | head -5
  dd if="$V" bs=512 skip=$((0x405000/512)) count=1 2>/dev/null | od -An -tx1 -N16
  dd if="$V" bs=512 skip=$((0x425000/512)) count=1 2>/dev/null | od -An -tx1 -N16
  N=$(ubinfo -d 0 -n factory | awk -F: '/Volume ID/{gsub(/ /,"",$2); print $2}')
  dd if=/dev/ubi0_$N bs=64k count=1 2>/dev/null | sha256sum
} > /tmp/testrun-after/report.txt

dmesg > /tmp/testrun-after/dmesg.txt
logread > /tmp/testrun-after/logread.txt
cat /etc/config/network /etc/config/wireless > /tmp/testrun-after/config.txt
tar -C /tmp -czf /tmp/testrun-after.tgz testrun-after
```

Плюс **лог UART** (полный, от нажатия reset до появления приглашения) — отдельным файлом.

Что приложить к отчёту:
- `testrun-before.tgz`, `testrun-after.tgz`, `console-sysupgrade.log`;
- `diff -u before/report.txt after/report.txt` (можно не весь, а только отличающиеся строки);
- скриншот наклейки с серийником/MAC (можно закрыть часть серийника, но сообщите первые 4–6 символов — PR проверяет префикс).

**Приватность:** в логах могут быть PPPoE-логин/пароль, ISP-VLAN и полный серийник.
Пароли и логины вырежьте, серийник/MAC оставьте (они нужны для диагностики).

---

## Что писать в комментарий к PR

Пишите **в том PR, который проверяли**. Если одной сборкой проверяли все три —
одинаковый заголовок, но в каждом PR свой блок. Ниже шаблоны (английский —
язык PR; по-русски можно добавить отдельным абзацем).

### Комментарий в PR #27056

```
Tested on Gemtek XR1710G (serial XR1710G2415..., 512 MiB Winbond SPI-NAND),
image: https://github.com/akorshun/openwrt/releases/tag/xr1710g-main-test-3pr-1
commit: <sha>, branch build/xr1710g-3pr-main-test
(base upstream/main c120679 + #27056 + #27037 + #26929).

Baseline: official snapshot r38665-43276866f7, flashed with sysupgrade -n
from SSH with a serial console attached (115200 8N1).

DSD found at 0x<...>, EEPROM magic at 0x<...> (usual layout / bad-block
relocated layout).

During sysupgrade, console printed:
    factory: rebuilt from DSD at 0x... and EEPROM at 0x... (WAN .., LAN ..)
(no "does not match", "incomplete EEPROM read", "candidates", "no free
eraseblock" messages).

After boot:
  ubinfo -d 0 -n factory: <paste>
  first 64 KiB sha256: <hash>
  ip -br link: <paste WAN/LAN MAC>
  WAN/LAN match the DSD/sticker: yes/no
  dmesg | grep -iE 'mt7996|eeprom': <paste>
  iw dev / client connected to 2.4/5/6 GHz: pass/fail

Factory-volume removal + repeated sysupgrade (if tested):
  rebuilt again: yes/no, hash: <...>, MACs stable: yes/no

Result: PASS / FAIL
Logs: <attachment or gist link>
```

### Комментарий в PR #27037

```
Tested on XR1710G (and/or W1700K) with the same combined test image
<release link>, commit <sha>. Baseline: official snapshot r38665-43276866f7.

Before:
  temp2_input=<...>, temp2_fault=<...>, temp1_input=<...>, temp4_input=<...>
After (and after a reboot):
  temp2_input/temp2_fault: absent
  temp1_input=<...>, temp4_input=<...>

Fan: pwm1_enable=2 (auto), fan1_input before=<...> rpm, after=<...> rpm
at <same load/temperature>; auto points unchanged: <paste>.

DTB: nct7802 node still present, RTD2 channel disabled.
Result: PASS / FAIL
Logs: <link>
```

### Комментарий в PR #26929

```
Tested on XR1710G with <release link>, commit <sha>.
NCT7802 enumerated as hwmon<N> on a boot with the MT7996 up, and as
hwmon<M> on a boot where the radio did not come up. The script found it by
name in both cases; logread | grep -i airoha_fan: <paste>, pwm1_enable=2.

Curve-write check: perturbed pwm1_auto_point1_temp/pwm to 30000/10, ran
`/etc/init.d/airoha_fan boot`, got 40000/54 and pwm1_enable=2, rc=0, log clean.

Result: PASS / FAIL
Logs: <link>
```

### Короткий сводный комментарий (форум / общий тред)

```
Board: <XR1710G / W1700K>, serial prefix: <...>
Image: xr1710g-main-test-3pr-1, commit <sha>
Baseline: <official snapshot rev>
Before: temp2=<...>, factory <ubinfo/hash>, MACs <...>, WiFi <...>
After:  temp2=<absent>, factory <ubinfo/hash>, MACs <...>, WiFi <...>
#27056: PASS/FAIL (factory rebuilt at 0x...; MACs correct)
#27037: PASS/FAIL (temp2 gone, fan still auto)
#26929: PASS/FAIL (found nct7802 as hwmon<N>, curve rewritten, log clean)
Regressions / notes: <...>
Logs: <links>
```

---

## Быстрый чеклист

- [ ] Скачал обычный снапшот, записал его ревизию, снял `report.txt` + `dmesg` + `logread` + UART-лог
- [ ] Выписал DSD/EEPROM смещения, MAC и серийник с наклейки
- [ ] Прошил тестовый билд через `sysupgrade -n`, log UART сохранён
- [ ] `factory`: том static 64 KiB, хеш/MAC/Wi-Fi в порядке, сообщение `rebuilt from DSD at ...`
- [ ] (опционально) удалил `factory` и перепрошился — том восстановился
- [ ] `temp2_*` исчезли и не вернулись после ребута, `temp1/temp4` живы
- [ ] `pwm1_enable=2`, RPM до/после при одинаковых условиях, лог `airoha_fan` чистый
- [ ] Собрал `testrun-after.tgz`, написал комментарии в PR по шаблонам выше

Если что-то не так: **не перепрошивайтесь сразу несколько раз подряд** — опишите,
что было в UART, и дайте лог. Повторная прошивка может перезаписать следы проблемы.
