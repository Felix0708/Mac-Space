#!/bin/bash
# Optional diagnostic, run from the source tree by the desktop user.
# Only macOS du runs with administrator privileges. Never record raw file names.
set -eu
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export LC_ALL=C
if [[ $EUID -eq 0 || $# -gt 0 ]]; then
  echo '일반 사용자로 인자 없이 실행하세요.' >&2
  exit 1
fi
project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"
mkdir -p .build
echo '여백 · 시스템 폴더 용량 확인'
echo '/private, /Library, /System/Volumes/Data/System 세 곳의 할당 용량만 읽습니다.'
echo '추가로 Spotlight 색인, 문서 버전, 파일 변경 이력 폴더의 합계를 확인합니다.'
echo '개인 파일을 변경하거나 권한 설정을 바꾸지 않습니다.'
echo '인증은 Mac에서만 진행하세요. 암호를 입력해도 화면에 글자가 보이지 않습니다.'
echo '접근할 수 없는 항목은 제외합니다. 합계를 계산하는 동안 기다려 주세요.'
# du writes diagnostics about inaccessible files to stderr. Filter both streams
# before displaying or storing any output. sudo prompts directly on the tty.
report="$(mktemp .build/system-usage.XXXXXXXX)"
trap 'rm -f -- "$report"' EXIT
set +e
/usr/bin/sudo -- /usr/bin/du -kx -d 2 /private /Library /System/Volumes/Data/System \
  /System/Volumes/Data/.Spotlight-V100 /System/Volumes/Data/.DocumentRevisions-V100 /System/Volumes/Data/.fseventsd 2>&1 |
  /usr/bin/awk -F '\t' '
  NF==2 && $1 ~ /^[0-9]+$/ && ($2 == "/private" || $2 == "/Library" || $2 == "/System/Volumes/Data/System" ||
    $2 ~ /^\/System\/Volumes\/Data\/\.(Spotlight-V100|DocumentRevisions-V100|fseventsd)$/ ||
    $2 ~ /^\/private\/var\/(folders|db|vm|tmp|log|root|protected|mobile|audit|run|networkd|containers|backups)$/ ||
    $2 ~ /^\/Library\/(Developer|Application Support|Caches|Logs|Updates|Apple|InstallerSandboxes)$/ ||
    $2 ~ /^\/System\/Volumes\/Data\/System\/Library\/(AssetsV2|Caches|PreinstalledAssetsV2)$/) {
      if (seen[$2]++) { bad=1; next }
      values[$2]=$1; next
    }
    /^du: / { denied++ }
    END {
      if (bad || !("/private" in values) || !("/Library" in values) || !("/System/Volumes/Data/System" in values)) exit 1
      for (key in values) printf "%s\t%s\n",values[key],key
      printf "%d\tread-warnings\n",denied
    }' > "$report"
status=("${PIPESTATUS[@]}")
set -e
if [[ ${status[0]} -gt 1 || ${status[1]} -ne 0 ]]; then
  echo '인증이 취소되었거나 세 폴더를 측정하지 못했습니다. 이전 결과는 그대로 유지합니다.' >&2
  exit 1
fi
/usr/bin/awk -F '\t' '$2=="read-warnings" {print "읽기 경고 " $1 "건";next} {printf "%7.2f GB   %s\n",$1*1024/1000000000,$2}' "$report"
/bin/mv -f "$report" .build/system-usage.tsv
echo '측정을 완료했습니다. 읽을 수 없는 항목과 공유 블록 차이가 남을 수 있습니다.'
if [[ -f scripts/compare-system.py ]] && /usr/bin/xcode-select -p >/dev/null 2>&1; then
  /usr/bin/python3 scripts/compare-system.py || echo '폴더 합계는 .build/system-usage.tsv에 보관했습니다.'
fi
