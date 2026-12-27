"""Compare a local Yeobaek scan with the opt-in system measurement."""
from datetime import datetime
import json
import os
from pathlib import Path
import tempfile
import time

DATA = '/System/Volumes/Data'
ROOTS = {'/Library':'공용 라이브러리','/private':'시스템 작업 데이터', DATA + '/System':'시스템 리소스'}
HIDDEN = {DATA + '/.Spotlight-V100':'Spotlight 검색 색인', DATA + '/.DocumentRevisions-V100':'문서 버전', DATA + '/.fseventsd':'파일 변경 기록'}
CACHE = Path.home() / 'Library/Caches/io.github.Felix0708.Yeobaek/storage-audit-v1.json'
SOURCE = Path(__file__).resolve().parents[1] / '.build/system-usage.tsv'

def combine(audit, raw, measured_at, now, device):
    scan_time = audit['date'] + 978307200
    if (not 0 <= now - scan_time <= 3600 or not 0 <= now - measured_at <= 3600
            or abs(scan_time - measured_at) > 600 or audit['device'] != device):
        raise ValueError('같은 디스크에서 10분 이내 간격으로 측정한 최근 결과가 필요합니다.')
    values = {}
    for line in raw.splitlines():
        count, key = line.split('\t')
        if key in values or not count.isdecimal():
            raise ValueError('측정값 형식 오류')
        values[key] = int(count)
    if 'read-warnings' not in values or not ROOTS.keys() <= values.keys():
        raise ValueError('측정한 폴더가 부족합니다.')
    warnings = values.pop('read-warnings')
    if any(x * 1024 > audit['capacity'] for x in values.values()):
        raise ValueError('측정 범위 초과')
    totals = {label: values[path]*1024 for path,label in ROOTS.items()}
    deltas = {label:total-audit['buckets'][label] for label,total in totals.items()}
    # Only these three roots are paired. Unknown hidden paths might already be
    # included in a scan, so never merge them into the original folder total.
    hidden = {label:values[p]*1024 for p,label in HIDDEN.items() if p in values}
    extended = dict(audit, systemSizes={**totals,**hidden}, systemMeasuredAt=measured_at, systemWarnings=warnings)
    return extended,deltas,hidden

def main():
    if os.geteuid() == 0:
        raise SystemExit('일반 사용자로 실행하세요.')
    try:
        if CACHE.is_symlink() or SOURCE.is_symlink() or CACHE.stat().st_size>8192 or SOURCE.stat().st_size>8192:
            raise ValueError('측정 파일 형식 오류')
        before = CACHE.read_bytes()
        measured_at = SOURCE.stat().st_mtime
        updated,deltas,hidden = combine(json.loads(before),SOURCE.read_text(),measured_at,time.time(),os.stat(DATA).st_dev)
        with tempfile.NamedTemporaryFile(dir=CACHE.parent, delete=False) as f:
            temp = Path(f.name)
            f.write(json.dumps(updated,ensure_ascii=False).encode())
        try:
            if before != CACHE.read_bytes():
                raise ValueError('조사 기록이 갱신되었습니다. 다시 비교하세요.')
            os.replace(temp,CACHE)
        finally:
            temp.unlink(missing_ok=True)
        print('관리자 측정',datetime.fromtimestamp(measured_at).strftime('%H:%M'),'읽기 경고',updated['systemWarnings'])
        for name,value in deltas.items():
            print(name, '%+.3f GB' % (value/1e9))
        print('세 곳의 합계 차이 %+.3f GB' % (sum(deltas.values())/1e9))
        for name in HIDDEN.values():
            print(name,'%.3f GB' % (hidden[name]/1e9) if name in hidden else '측정값 없음')
        print('여백의 저장 공간에서 비교 결과를 불러오세요.')
    except (OSError,ValueError,TypeError,KeyError) as error:
        raise SystemExit('비교 중단 · ' + str(error)) from None

if __name__ == '__main__':
    main()
