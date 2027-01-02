"""Stage an isolated, disposable 1,080-page library project on an iOS simulator."""
from pathlib import Path
import json
import subprocess
import sys
import uuid

bundle = 'app.llfne.pdfstudio.mobile'
data = Path(subprocess.check_output(['xcrun', 'simctl', 'get_app_container', sys.argv[1], bundle, 'data'], text=True).strip())
assert 'CoreSimulator' in data.parts and data.is_dir()
scan = data / 'Documents/Stress-10GiB.pdf'
assert scan.stat().st_size > 10 * 1024**3
project = data / 'Library/Application Support/Documents' / str(uuid.uuid4()).upper()
source = str(uuid.uuid4()).upper()
(project / source).mkdir(parents=True, exist_ok=False)
subprocess.run(['cp', '-c', scan, project / source / scan.name], check=True)
manifest = {
    'pages': [dict(filename=scan.name, folder=source, number=n, rotation=0) for n in range(1, 1081)],
    'title': 'Stress Reader 1080', 'index': 0, 'isPinned': True,
    'recipe': dict(edges=['0', '0', '60', '0'], relative=False, mirror=False, range='', scope='全部页面',
                   note=dict(gap=6, texture=100, pattern='方格', stock='米黄')),
}
(project / 'project.json').write_text(json.dumps(manifest, ensure_ascii=False), encoding='utf-8')
print(project.name)
