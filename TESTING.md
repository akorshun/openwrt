# Тест прошивки: main + 3 PR

Релиз `xr1710g-main-test-3pr-1`, платы XR1710G / W1700K. Тестовая, не официальная.

## 3 шага

1. Скачай официальный snapshot и тестовый `.itb`, проверь `sha256sum -c sha256sums`.
2. Залей **snapshot** → запусти три скрипта из релиза → сохрани `/tmp/tester/*.txt` на ПК. Это **БЫЛО**.
3. Залей **тестовый** `.itb`: `sysupgrade -n -v /tmp/<file>.itb` → запусти те же три скрипта → сохрани. Это **СТАЛО**.

Скрипты (в активах релиза): `log-27056.sh` (factory/MAC/Wi-Fi), `log-27037.sh` (температуры),
`log-26929.sh` (вентилятор). Запуск: `sh log-27056.sh` и т.д. — вывод сам сохранится в `/tmp/tester/`.

UART (115200 8N1) нужен, если ставишь со стока или проверяешь восстановление factory;
запиши лог консоли при sysupgrade — там видно `factory: rebuilt from DSD at 0x...`.
Авария: TFTP-сервер `192.168.1.254` с `*-initramfs-recovery.itb`, reset через 1–2 с после включения,
держать 15–20 с, recovery на `192.168.1.1`. Не шей поверх «full UBI» (naoki66).

## Что написать в PR

Для каждого PR отдельно: **что было без PR → что стало с PR → PASS/FAIL**. Логи можно приложить, а можно и не прикладывать.

```
#27056
BEFORE (snapshot r...): factory <...>, MAC <...>, WiFi <...>
AFTER (test <sha>): factory <...>, MAC <...>, WiFi <...>, UART: factory rebuilt at 0x...
RESULT: PASS/FAIL. Logs: yes/no (<link>).

#27037
BEFORE: temp2=<...>, temp2_fault=<...>, temp1=<...>, temp4=<...>
AFTER: temp2 absent, temp1=<...>, temp4=<...>, fan auto
RESULT: PASS/FAIL. Logs: yes/no.

#26929
BEFORE: nct7802=hwmon<N>, logread <...>
AFTER: nct7802=hwmon<N>, pwm1_enable=2, logread clean
RESULT: PASS/FAIL. Logs: yes/no.
```

Проверки: `factory` static 64 KiB и MAC по наклейке; `temp2_*` исчезли и не вернулись после ребута;
`pwm1_enable=2`, в `logread` нет `airoha_fan` ошибок. Если что-то не так — напиши строки из лога.

Не убирай из отчёта серийник и MAC — они нужны для диагностики. Логин/пароль PPPoE вырежь.
