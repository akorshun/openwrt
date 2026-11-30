#!/bin/sh
# Host-side tests for the XR1710G vendor scanners and factory rebuild path.
# Run from the repository root:
#   sh target/linux/airoha/an7581/tests/test-gemtek-factory.sh
# shellcheck disable=SC2329
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck disable=SC1091
. "$ROOT/base-files/lib/upgrade/platform.sh"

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

WORK=$(command mktemp -d)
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

	gemtek_find_eeprom "$VENDOR" "$EBS" "$SIZE" "$((dsd_off + 0x5000))" || fail "$name: EEPROM not found"
	[ "$GEMTEK_EEPROM_OFFSET" -eq "$((eeprom_off))" ] || fail "$name: wrong EEPROM offset"
	echo "PASS $name"
}

check_layout original-layout 0x400000 0x405000 lf
check_layout relocated-layout 0x420000 0x425000 nul
check_layout crlf-layout 0x440000 0x445000 crlf

gemtek_find_eeprom "$VENDOR" "$EBS" "$SIZE" "" || fail 'EEPROM fallback scan not found'
[ "$GEMTEK_EEPROM_OFFSET" -eq "$((0x445000))" ] || fail 'EEPROM fallback scan returned the wrong offset'
echo 'PASS EEPROM fallback scan'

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

PREPARE_VENDOR="$WORK/prepare-vendor.bin"
FACTORY_VOL="$WORK/factory-vol"
ACTIONS="$WORK/actions"
TMPN=0
VOL_PRESENT=0
VOL_TYPE=static
VOL_RESERVED=1
VOL_USABLE=126976
AVAIL=0
FAIL_UBIRMVOL=0
FAIL_UBIMKVOL=0
FAIL_UBIUPDATEVOL=0
FAIL_UBIRSVOL=0
FAIL_EEPROM_READ=0
CORRUPT_VOL=0

VENDOR="$PREPARE_VENDOR"
rm -f "$PREPARE_VENDOR"
truncate -s "$SIZE" "$PREPARE_VENDOR"
write_dsd 0x420000 nul
write_eeprom 0x425000

cat() {
	case "$1" in
	/sys/class/mtd/mtd0/erasesize) echo 131072 ;;
	/sys/class/mtd/mtd0/size) echo "$SIZE" ;;
	/sys/class/ubi/ubi0/avail_eraseblocks) echo "$AVAIL" ;;
	/sys/class/ubi/ubi0/eraseblock_size) echo 126976 ;;
	/sys/class/ubi/ubi0_2/reserved_ebs) echo "$VOL_RESERVED" ;;
	/sys/class/ubi/ubi0_2/usable_eb_size) echo "$VOL_USABLE" ;;
	/sys/class/ubi/ubi0_2/type) echo "$VOL_TYPE" ;;
	/sys/class/ubi/ubi0_5/reserved_ebs) echo 3221 ;;
	/sys/class/ubi/ubi0_5/usable_eb_size) echo 126976 ;;
	*) command cat "$@" ;;
	esac
}
nand_find_ubi() { echo ubi0; }
find_mtd_index() { echo 0; }
nand_find_volume() {
	if [ "$2" = factory ] && [ "$VOL_PRESENT" = 1 ]; then
		echo ubi0_2
	elif [ "$2" = rootfs_data ]; then
		echo ubi0_5
	fi
	return 0
}
dd() {
	case "$1" in
	if=/dev/mtd0|if=/dev/ubi0_2)
		[ "$1" = if=/dev/mtd0 ] && src=$PREPARE_VENDOR || src=$FACTORY_VOL
		shift
		short=0
		for arg in "$@"; do
			[ "$arg" = count=15 ] && short=1
		done
		if [ "$FAIL_EEPROM_READ" = 1 ] && [ "$short" = 1 ]; then
			echo shortread >> "$ACTIONS"
			return 1
		fi
		set -- "if=$src" "$@"
		;;
	esac
	command dd "$@"
}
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
	[ "$file" = /dev/mtd0 ] && file=$PREPARE_VENDOR
	[ "$file" = /dev/ubi0_2 ] && file=$FACTORY_VOL
	od -An -tx1 -j "$skip" -N "$count" "$file" | tr -d ' \n'
}
ubirmvol() {
	echo "ubirmvol $*" >> "$ACTIONS"
	[ "$FAIL_UBIRMVOL" = 1 ] && return 1
	VOL_PRESENT=0
	AVAIL=$((AVAIL + 1))
	rm -f "$FACTORY_VOL"
}
ubimkvol() {
	echo "ubimkvol $*" >> "$ACTIONS"
	[ "$FAIL_UBIMKVOL" = 1 ] && return 1
	truncate -s 65536 "$FACTORY_VOL"
	VOL_PRESENT=1
	AVAIL=$((AVAIL - 1))
}
ubiupdatevol() {
	echo "ubiupdatevol $*" >> "$ACTIONS"
	[ "$FAIL_UBIUPDATEVOL" = 1 ] && return 1
	if [ "$1" = "-t" ]; then
		: > "$FACTORY_VOL"
		return 0
	fi
	cp "$2" "$FACTORY_VOL"
	[ "$CORRUPT_VOL" = 1 ] && printf '\377' | dd of="$FACTORY_VOL" bs=1 seek=0 conv=notrunc 2>/dev/null
	return 0
}
ubirsvol() {
	echo "ubirsvol $*" >> "$ACTIONS"
	[ "$FAIL_UBIRSVOL" = 1 ] && return 1
	AVAIL=$((AVAIL + 1))
}
mktemp() {
	TMPN=$(command cat "$WORK/tmpcounter" 2>/dev/null || echo 0)
	TMPN=$((TMPN + 1))
	echo "$TMPN" > "$WORK/tmpcounter"
	echo "$WORK/tmp.$TMPN"
}
v() { echo "v:$*" >> "$ACTIONS"; }

reset_prepare() {
	VOL_PRESENT=$1
	AVAIL=$2
	VOL_TYPE=static
	VOL_RESERVED=1
	VOL_USABLE=126976
	FAIL_UBIRMVOL=0
	FAIL_UBIMKVOL=0
	FAIL_UBIUPDATEVOL=0
	FAIL_UBIRSVOL=0
	FAIL_EEPROM_READ=0
	CORRUPT_VOL=0
	rm -f "$FACTORY_VOL" "$ACTIONS" "$WORK"/tmp.* "$WORK/tmpcounter"
	if [ "$VOL_PRESENT" = 1 ]; then
		truncate -s 126976 "$FACTORY_VOL"
	fi
}

run_prepare() {
	gemtek_prepare_factory || fail "$1: prepare returned an error"
	for tmp in "$WORK"/tmp.*; do
		[ ! -e "$tmp" ] || fail "$1: temporary files left behind"
	done
}

check_factory_image() {
	[ "$VOL_PRESENT" = 1 ] || fail "$1: factory volume missing"
	[ "$(wc -c < "$FACTORY_VOL")" -eq 65536 ] || fail "$1: factory size is wrong"
	[ "$(od -An -tx1 -j "$((0x5000))" -N6 "$FACTORY_VOL" | tr -d ' \n')" = 005828d788e3 ] \
		|| fail "$1: factory WAN MAC is wrong"
	[ "$(od -An -tx1 -j "$((0x6000))" -N6 "$FACTORY_VOL" | tr -d ' \n')" = 005828d788e4 ] \
		|| fail "$1: factory LAN MAC is wrong"
}

reset_prepare 0 0
run_prepare 'missing volume'
check_factory_image 'missing volume'
grep -q '^ubirsvol ' "$ACTIONS" || fail 'missing volume: rootfs_data was not shrunk'
grep -q '^ubimkvol ' "$ACTIONS" || fail 'missing volume: factory was not created'
grep -q '^ubiupdatevol ' "$ACTIONS" || fail 'missing volume: factory was not written'
grep -q 'factory: rebuilt from DSD at 0x420000' "$ACTIONS" || fail 'missing volume: no success log'
echo 'PASS missing factory rebuilt and space reclaimed'

reset_prepare 1 0
run_prepare 'empty volume'
check_factory_image 'empty volume'
! grep -q '^ubirmvol ' "$ACTIONS" || fail 'empty volume: volume was removed instead of updated'
! grep -q '^ubimkvol ' "$ACTIONS" || fail 'empty volume: volume was recreated instead of updated'
grep -q '^ubiupdatevol ' "$ACTIONS" || fail 'empty volume: factory was not written'
grep -q 'in place' "$ACTIONS" || fail 'empty volume: in-place update was not logged'
echo 'PASS empty static factory updated in place'

reset_prepare 1 0
VOL_TYPE=dynamic
run_prepare 'dynamic volume'
check_factory_image 'dynamic volume'
grep -q '^ubirmvol ' "$ACTIONS" || fail 'dynamic volume: volume was not removed'
grep -q '^ubimkvol ' "$ACTIONS" || fail 'dynamic volume: factory was not recreated'
echo 'PASS dynamic factory volume recreated'

reset_prepare 1 0
VOL_USABLE=4096
run_prepare 'undersized volume'
check_factory_image 'undersized volume'
grep -q '^ubirmvol ' "$ACTIONS" || fail 'undersized volume: volume was not removed'
grep -q '^ubimkvol ' "$ACTIONS" || fail 'undersized volume: factory was not recreated'
echo 'PASS undersized factory volume recreated'

reset_prepare 1 0
FAIL_EEPROM_READ=1
run_prepare 'short EEPROM read'
[ "$VOL_PRESENT" = 1 ] || fail 'short read: existing volume was removed'
! grep -q '^ubirmvol ' "$ACTIONS" || fail 'short read: volume removed before image was ready'
echo 'PASS existing volume kept on a short read'

reset_prepare 1 0
VOL_TYPE=dynamic
FAIL_UBIRMVOL=1
run_prepare 'ubirmvol failure'
[ "$VOL_PRESENT" = 1 ] || fail 'ubirmvol failure: existing volume disappeared'
! grep -q '^ubimkvol ' "$ACTIONS" || fail 'ubirmvol failure: factory was created anyway'
echo 'PASS ubirmvol failure is non-blocking'

reset_prepare 0 1
FAIL_UBIMKVOL=1
run_prepare 'ubimkvol failure'
! grep -q '^ubiupdatevol ' "$ACTIONS" || fail 'ubimkvol failure: volume was written anyway'
echo 'PASS ubimkvol failure is non-blocking'

reset_prepare 0 1
FAIL_UBIUPDATEVOL=1
run_prepare 'ubiupdatevol failure'
grep -q '^ubiupdatevol ' "$ACTIONS" || fail 'ubiupdatevol failure: write was not attempted'
echo 'PASS ubiupdatevol failure is non-blocking'

reset_prepare 1 0
CORRUPT_VOL=1
run_prepare 'corrupt volume'
[ "$VOL_PRESENT" = 1 ] || fail 'corrupt volume: mismatched volume was removed'
[ ! -s "$FACTORY_VOL" ] || fail 'corrupt volume: mismatched volume was not truncated'
grep -q '^ubiupdatevol -t ' "$ACTIONS" || fail 'corrupt volume: mismatched volume was not truncated'
echo 'PASS mismatched volume truncated'

reset_prepare 0 0
FAIL_UBIRSVOL=1
run_prepare 'ubirsvol failure'
! grep -q '^ubimkvol ' "$ACTIONS" || fail 'ubirsvol failure: factory was created anyway'
echo 'PASS ubirsvol failure is non-blocking'

echo 'all Gemtek factory tests passed'
