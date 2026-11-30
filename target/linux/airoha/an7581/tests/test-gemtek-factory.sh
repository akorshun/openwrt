#!/bin/sh
# Test the vendor DSD/EEPROM scanners without touching UBI or /dev/mtd.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/base-files/lib/upgrade/platform.sh"

v() { :; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# Minimal hexdump replacement for host test environments without bsdextrautils.
hexdump() {
	skip=0
	count=2
	file=
	while [ "$#" -gt 0 ]; do
		case "$1" in
		-v) shift ;;
		-s) skip=$(($2)); shift 2 ;;
		-n) count=$(($2)); shift 2 ;;
		-e) shift 2 ;;
		*) file=$1; shift ;;
		esac
	done
	od -An -tx1 -j "$skip" -N "$count" "$file" | tr -d ' \n'
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
VENDOR="$WORK/vendor.bin"
EBS=0x20000
SIZE=6291456

write_dsd() {
	off=$1
	sep=$2
	case "$sep" in
	nul)
		printf 'wan_mac=00:58:28:D7:88:E3\000lan_mac=00:58:28:D7:88:E4\000fan_id=sunon_XR1710G\000serial_number=XR1710G2415005650\000'
		;;
	crlf)
		printf 'wan_mac=00:58:28:D7:88:E3\r\nlan_mac=00:58:28:D7:88:E4\r\nfan_id=sunon_XR1710G\r\nserial_number=XR1710G2415005650\r\n'
		;;
	*)
		printf 'wan_mac=00:58:28:D7:88:E3\nlan_mac=00:58:28:D7:88:E4\nfan_id=sunon_XR1710G\nserial_number=XR1710G2415005650\n'
		;;
	esac | dd of="$VENDOR" bs=1 seek="$((off))" conv=notrunc 2>/dev/null
}

write_eeprom() {
	printf '\220\171\132' | dd of="$VENDOR" bs=1 seek="$(($1))" conv=notrunc 2>/dev/null
}

check_layout() {
	name=$1
	dsd_off=$2
	eeprom_off=$3
	sep=$4

	rm -f "$VENDOR"
	truncate -s "$SIZE" "$VENDOR"
	write_dsd "$dsd_off" "$sep"
	write_eeprom "$eeprom_off"

	gemtek_scan_vendor "$VENDOR" "$EBS" "$SIZE" || fail "$name: DSD not found"
	[ "$GEMTEK_DSD_OFFSET" -eq "$((dsd_off))" ] || fail "$name: wrong DSD offset"
	[ "$GEMTEK_DSD_WAN" = '00:58:28:D7:88:E3' ] || fail "$name: wrong WAN MAC"
	[ "$GEMTEK_DSD_LAN" = '00:58:28:D7:88:E4' ] || fail "$name: wrong LAN MAC"
	[ "$GEMTEK_DSD_FAN" = 'sunon_XR1710G' ] || fail "$name: wrong fan ID"
	[ "$GEMTEK_DSD_SERIAL" = 'XR1710G2415005650' ] || fail "$name: wrong serial number"

	gemtek_find_eeprom "$VENDOR" "$EBS" "$SIZE" || fail "$name: EEPROM not found"
	[ "$GEMTEK_EEPROM_OFFSET" -eq "$((eeprom_off))" ] || fail "$name: wrong EEPROM offset"
	echo "PASS $name"
}

check_layout original-layout 0x400000 0x405000 lf
check_layout relocated-layout 0x420000 0x425000 nul
check_layout crlf-layout 0x440000 0x445000 crlf

rm -f "$VENDOR"
truncate -s "$SIZE" "$VENDOR"
write_dsd 0x400000 lf
write_dsd 0x420000 lf
if gemtek_scan_vendor "$VENDOR" "$EBS" "$SIZE"; then
	fail 'ambiguous DSD records were accepted'
fi
echo 'PASS ambiguous DSD rejected'

rm -f "$VENDOR"
truncate -s "$SIZE" "$VENDOR"
write_dsd 0x400000 lf
write_eeprom 0x405000
write_eeprom 0x425000
if gemtek_find_eeprom "$VENDOR" "$EBS" "$SIZE"; then
	fail 'ambiguous EEPROM records were accepted'
fi
echo 'PASS ambiguous EEPROM rejected'

AVAIL=0
cat() {
	case "$1" in
	/sys/class/ubi/ubi0/avail_eraseblocks) echo "$AVAIL" ;;
	/sys/class/ubi/ubi0/eraseblock_size) echo 126976 ;;
	/sys/class/ubi/ubi0_5/reserved_ebs) echo 3221 ;;
	*) command cat "$@" ;;
	esac
}
nand_find_volume() { echo ubi0_5; }
ubirsvol() { echo "$*" > "$WORK/ubirsvol.args"; }

gemtek_make_factory_space ubi0
[ "$(cat "$WORK/ubirsvol.args")" = "/dev/ubi0 -n 5 -s $(((3221 - 1) * 126976))" ] \
	|| fail 'factory space was not reclaimed from rootfs_data'
echo 'PASS factory space reclaimed from rootfs_data'

AVAIL=1
rm -f "$WORK/ubirsvol.args"
gemtek_make_factory_space ubi0
[ ! -e "$WORK/ubirsvol.args" ] || fail 'rootfs_data resized although a free eraseblock existed'
echo 'PASS free eraseblock used as is'

echo 'all Gemtek factory scanner tests passed'
