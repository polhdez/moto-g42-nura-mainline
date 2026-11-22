#!/bin/sh
# Look up how Android/downstream describes a piece of hardware, to port it.
#
#   tools/dev/ref.sh dt <pattern>      nodes in the live downstream DT matching a
#                                      compatible/node name/label, printed whole
#   tools/dev/ref.sh src <compatible>  downstream drivers handling a compatible
#   tools/dev/ref.sh mainline <compat> mainline drivers + bindings for a compatible
#
# e.g. ref.sh dt wcn3990   ref.sh dt sgm4154   ref.sh src qcom,wcn3990-wifi
. "$(dirname "$0")/env.sh"
what=${1:?usage: $0 dt|src|mainline <pattern>}
pat=${2:?usage: $0 dt|src|mainline <pattern>}
case $what in
dt)
	[ -f "$REF_DTS" ] || { echo "REF_DTS=$REF_DTS not found (dtc -I fs /proc/device-tree on Android)" >&2; exit 1; }
	python3 - "$REF_DTS" "$pat" <<'PY'
import re, sys
text = open(sys.argv[1]).read().splitlines()
pat = re.compile(sys.argv[2], re.I)
stack, shown = [], 0
for i, line in enumerate(text):
    if line.rstrip().endswith("{"):
        stack.append(i)
    elif line.strip().startswith("};") and stack:
        start = stack.pop()
        block = text[start:i + 1]
        # report the innermost node whose own header/properties match
        own = [l for l in block[1:] if not l.rstrip().endswith("{")]
        if pat.search(block[0]) or any(pat.search(l) for l in own[:40]):
            if not any(start <= s for s in getattr(sys, "_seen", [])):
                print("\n".join(block)); print()
                shown += 1
                sys._seen = getattr(sys, "_seen", []) + [start]
        if shown >= 6:
            break
PY
	grep -n -iE "$pat" "$REF_DTS" | head -20 | sed 's/^/  ref: /' >&2
	;;
src)
	grep -rlI --include='*.c' -e "\"$pat\"" "$REF_KERNEL" 2>/dev/null | sed "s|$REF_KERNEL/||"
	;;
mainline)
	grep -rlI --include='*.c' -e "\"$pat\"" "$KDIR/drivers" "$KDIR/sound" 2>/dev/null | sed "s|$KDIR/||"
	grep -rlI -e "$pat" "$KDIR/Documentation/devicetree/bindings" 2>/dev/null | sed "s|$KDIR/||"
	grep -rn -e "\"$pat\"" "$KDIR/arch/arm64/boot/dts/qcom" 2>/dev/null | head -10 | sed "s|$KDIR/||"
	;;
*) echo "usage: $0 dt|src|mainline <pattern>" >&2; exit 1 ;;
esac
