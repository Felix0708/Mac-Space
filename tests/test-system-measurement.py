"""Exercise the reporting pipeline with synthetic data, never invoking sudo."""
import subprocess
import tempfile
from pathlib import Path

src = Path(__file__).resolve().parents[1] / 'scripts' / 'measure-system.command'
script = src.read_text()
command = src.read_text().split(' 2>&1 |')[0].split('set +e\n')[-1]
assert command.replace(chr(92) + '\n', '').split() == [
    '/usr/bin/sudo', '--', '/usr/bin/du', '-kx', '-d', '2', '/private', '/Library',
    '/System/Volumes/Data/System', '/System/Volumes/Data/.Spotlight-V100',
    '/System/Volumes/Data/.DocumentRevisions-V100', '/System/Volumes/Data/.fseventsd'
]
assert script.count(command) == 1
script = script.replace(command, '/bin/cat')
assert '/usr/bin/sudo' not in script
data = '111\t/private\n222\t/Library\n333\t/System/Volumes/Data/System\n'
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    path = root / 'scripts' / 'test.command'
    path.parent.mkdir()
    path.write_text(script)
    report = root / '.build/system-usage.tsv'
    def run(raw):
        return subprocess.run(['/bin/bash', str(path)], text=True, input=raw, capture_output=True)
    result = run(data + '11\t/private/var/folders\n19\t/Library/private-name\ndu: private-name: Permission denied\n')
    assert result.returncode == 0, result.stderr
    saved = report.read_text()
    assert 'private-name' not in saved + result.stdout + result.stderr
    assert '11\t/private/var/folders' in saved and '1\tread-warnings' in saved
    for raw in ['', '1\t/private\n', data + '45\t/Library\n']:
        assert run(raw).returncode != 0 and report.read_text() == saved
    assert list(report.parent.iterdir()) == [report]
print('PASS: fixed system paths, redaction, duplicate and partial rejection, previous totals preserved')

import runpy
helpers = runpy.run_path(str(src.with_name('compare-system.py')))
combine = helpers['combine']
audit = {'date':100,'device':5,'capacity':1_000_000,'measured':600,'buckets':dict.fromkeys(helpers['ROOTS'].values(),1024)}
now = 978307350
sample = data + '2\tread-warnings\n45\t/System/Volumes/Data/.fseventsd\n'
result,changes,hidden = combine(audit,sample,now,now,5)
assert result['measured']==600 and sum(changes.values())==(111+222+333-3)*1024
assert 'systemSizes' not in audit and result['systemWarnings']==2 and list(hidden.values())==[45*1024]
for raw,stamp,device in [(sample,now,3),(sample,now-800,5),(sample,now+1,5),('2\tread-warnings\n',now,5),(sample+data,now,5)]:
    try:
        combine(audit,raw,stamp,now,device)
    except ValueError:
        continue
    raise AssertionError('Invalid data accepted')
print('PASS: paired totals, no double-counting, device/time and data checks')
