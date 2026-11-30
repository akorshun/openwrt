RAMFS_COPY_BIN='fitblk fit_check_sign tr'

REQUIRE_IMAGE_METADATA=1

gemtek_factory_valid() {
	local vol="$1"
	local off mac

	[ "$(hexdump -v -n 2 -e '2/1 "%02x"' "$vol")" = "9079" ] || return 1

	for off in 0x5000 0x6000; do
		mac="$(hexdump -v -s $((off)) -n 6 -e '6/1 "%02x"' "$vol")"
		case "$mac" in
		000000000000|ffffffffffff|?[13579bdf]*)
			return 1
			;;
		esac
	done
}

gemtek_mac_bytes() {
	printf "$(echo "$1" | sed 's/^/\\x/;s/:/\\x/g')"
}

# NAND bad-block relocation can move the provisioned DSD and EEPROM by whole
# erase blocks. Scan the vendor area instead of assuming fixed offsets.
# Results are returned in the GEMTEK_DSD_* and GEMTEK_EEPROM_OFFSET globals.
gemtek_scan_vendor() {
	local mtd="$1" ebs="$2" size="$3"
	local off dsd count=0

	GEMTEK_DSD_OFFSET=-1
	GEMTEK_DSD_DATA=
	GEMTEK_DSD_WAN=
	GEMTEK_DSD_LAN=
	GEMTEK_DSD_FAN=
	GEMTEK_DSD_SERIAL=

	off=$((0x400000))
	while [ "$off" -lt "$size" ]; do
		dsd="$(dd if="$mtd" bs=4096 skip=$((off / 4096)) count=1 2>/dev/null | tr -c ' -~' '\n')"
		if printf '%s\n' "$dsd" | grep -q '^wan_mac=' &&
		   printf '%s\n' "$dsd" | grep -q '^lan_mac=' &&
		   printf '%s\n' "$dsd" | grep -q '^fan_id=' &&
		   printf '%s\n' "$dsd" | grep -q '^serial_number='; then
			count=$((count + 1))
			GEMTEK_DSD_OFFSET=$off
			GEMTEK_DSD_DATA=$dsd
		fi
		off=$((off + ebs))
	done

	[ "$count" -eq 1 ] || return 1
	GEMTEK_DSD_WAN="$(printf '%s\n' "$GEMTEK_DSD_DATA" | sed -n 's/^wan_mac=//p' | head -n 1)"
	GEMTEK_DSD_LAN="$(printf '%s\n' "$GEMTEK_DSD_DATA" | sed -n 's/^lan_mac=//p' | head -n 1)"
	GEMTEK_DSD_FAN="$(printf '%s\n' "$GEMTEK_DSD_DATA" | sed -n 's/^fan_id=//p' | head -n 1)"
	GEMTEK_DSD_SERIAL="$(printf '%s\n' "$GEMTEK_DSD_DATA" | sed -n 's/^serial_number=//p' | head -n 1)"
}

gemtek_find_eeprom() {
	local mtd="$1" ebs="$2" size="$3"
	local off candidate count=0

	GEMTEK_EEPROM_OFFSET=-1
	off=$((0x400000))
	while [ "$off" -lt "$size" ]; do
		candidate=$((off + 0x5000))
		if [ "$candidate" -lt "$size" ] &&
		   [ "$(hexdump -v -s "$candidate" -n 2 -e '2/1 "%02x"' "$mtd" 2>/dev/null)" = "9079" ]; then
			GEMTEK_EEPROM_OFFSET=$candidate
			count=$((count + 1))
		fi
		off=$((off + ebs))
	done

	[ "$count" -eq 1 ]
}

# The factory volume (MT7996 EEPROM and the MAC addresses) is built from the
# vendor partition, which the install leaves untouched. Rebuild it when it is
# missing or empty, as after the chainloader formatted the ubi partition.
gemtek_prepare_factory() {
	local ubidev vol volid mtd mtd_name ebs size eeprom wan lan fan serial mac
	local blob="/tmp/factory.bin"

	ubidev="$(nand_find_ubi ubi)" || {
		v "factory: no UBI device found, not rebuilding"
		return 1
	}
	vol="$(nand_find_volume "$ubidev" factory)"
	[ -n "$vol" ] && gemtek_factory_valid "/dev/$vol" && return 0

	mtd="$(find_mtd_index vendor)"
	[ -n "$mtd" ] || {
		v "factory: no vendor partition found, not rebuilding"
		return 1
	}
	mtd="/dev/mtd$mtd"
	mtd_name=${mtd#/dev/}
	ebs="$(cat "/sys/class/mtd/$mtd_name/erasesize")"
	size="$(cat "/sys/class/mtd/$mtd_name/size")"

	gemtek_scan_vendor "$mtd" "$ebs" "$size" || {
		v "factory: no unique complete DSD in the vendor partition, not rebuilding"
		return 1
	}
	wan=$GEMTEK_DSD_WAN
	lan=$GEMTEK_DSD_LAN
	fan=$GEMTEK_DSD_FAN
	serial=$GEMTEK_DSD_SERIAL

	case "$serial" in
	XR1710G*) ;;
	*)
		v "factory: serial number '$serial' does not match, not rebuilding"
		return 1
		;;
	esac

	for mac in "$wan" "$lan"; do
		echo "$mac" | grep -qE '^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$' || {
			v "factory: invalid MAC '$mac' in the vendor partition, not rebuilding"
			return 1
		}
	done

	gemtek_find_eeprom "$mtd" "$ebs" "$size" || {
		v "factory: no unique Wi-Fi EEPROM in the vendor partition, not rebuilding"
		return 1
	}
	eeprom=$GEMTEK_EEPROM_OFFSET

	dd if=/dev/zero of="$blob" bs=4096 count=16 2>/dev/null
	dd if="$mtd" bs=512 skip=$((eeprom / 512)) count=15 2>/dev/null | \
		dd of="$blob" conv=notrunc 2>/dev/null
	gemtek_mac_bytes "$wan" | dd of="$blob" bs=4096 seek=5 conv=notrunc 2>/dev/null
	gemtek_mac_bytes "$lan" | dd of="$blob" bs=4096 seek=6 conv=notrunc 2>/dev/null
	printf '%s' "$fan" | dd of="$blob" bs=4096 seek=7 conv=notrunc 2>/dev/null
	printf '%s' "$serial" | dd of="$blob" bs=4096 seek=8 conv=notrunc 2>/dev/null

	# An empty static volume has data_bytes=0 and cannot be updated in place.
	# Recreate it with the correct static size before writing the new blob.
	if [ -n "$vol" ]; then
		volid=${vol##*_}
		ubirmvol "/dev/$ubidev" -n "$volid" || {
			v "factory: cannot remove the invalid volume, not rebuilding"
			return 1
		}
		vol=
	fi
	ubimkvol "/dev/$ubidev" -N factory -t static -s $((0x10000)) || {
		v "factory: cannot create the volume, not rebuilding"
		return 1
	}
	vol="$(nand_find_volume "$ubidev" factory)"
	[ -n "$vol" ] || {
		v "factory: created volume not found, not rebuilding"
		return 1
	}
	ubiupdatevol "/dev/$vol" "$blob" || {
		v "factory: cannot write the volume, not rebuilding"
		return 1
	}
	gemtek_factory_valid "/dev/$vol" || {
		v "factory: rebuilt volume failed validation, not rebuilding"
		return 1
	}

	v "factory: rebuilt from DSD at $(printf '0x%x' "$GEMTEK_DSD_OFFSET") and EEPROM at $(printf '0x%x' "$eeprom") (WAN $wan, LAN $lan)"
	rm -f "$blob"
}

nokia_initial_setup()
{
	[ "$(rootfs_type)" = "tmpfs" ] || return 0

	fw_setenv bootcmd "flash read 0xc0000 0x800000 0x85000000; bootm 0x85000000"
}

platform_check_image() {
	local board=$(board_name)

	[ "$#" -gt 1 ] && return 1

	case "$board" in
	gemtek,xr1710g-ubi|\
	nokia,xg-040g-md-ubi|\
	quantum,q1000k-ubi)
		fit_check_image "$1"
		return $?
		;;
	nokia,xg-040g-md)
		nand_do_platform_check "$board" "$1"
		return $?
		;;
	esac

	return 0
}

platform_do_upgrade() {
	local board=$(board_name)

	case "$board" in
		gemtek,w1700k-ubi|\
		nokia,xg-040g-md-ubi|\
		quantum,q1000k-ubi)
			fit_do_upgrade "$1"
			;;
		gemtek,xr1710g-ubi)
			gemtek_prepare_factory || return 1
			fit_do_upgrade "$1"
			;;
		*)
			nand_do_upgrade "$1"
			;;
	esac
}

platform_pre_upgrade() {
	local board=$(board_name)

	case "$board" in
	nokia,xg-040g-md)
		nokia_initial_setup
		;;
	*)
		;;
	esac
}
