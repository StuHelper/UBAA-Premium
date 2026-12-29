"""由受版本控制的声明生成客户端随附的离线许可副本。"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = ROOT / 'packages/ubaa_app/assets/legal/notices.txt'


def notices():
    materials = [
        ROOT / 'LICENSE-ADDITIONAL.md',
        ROOT / 'LICENSE',
        ROOT / 'docs/licenses/ubaa-upstream-MIT.txt',
        ROOT / 'THIRD_PARTY_NOTICES.md',
        *sorted((ROOT / 'docs/licenses').glob('*.txt')),
        *sorted((ROOT / 'packages').glob('*/LICENSE*')),
        ROOT / 'packages/ubaa_bindings/cargokit/LICENSE',
    ]
    joined = '\n\n'.join(
        f'—— {path.relative_to(ROOT).as_posix()} ——\n\n{path.read_text(encoding="utf-8").rstrip()}'
        for path in dict.fromkeys(materials)
    )
    return '\n'.join(line.rstrip() for line in joined.splitlines()) + '\n'


if __name__ == '__main__':
    OUTPUT.write_text(notices(), encoding='utf-8', newline='\n')
