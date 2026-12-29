"""构建 arm64-v8a APK。在独立签名环境中核验 Premium 身份，只输出 APK 和摘要。"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import tempfile
import tomllib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / 'apps/ubaa_flutter'
UNSIGNED = APP / 'build/app/outputs/flutter-apk/app-release.apk'
SIGNING = ROOT / '.sign/android/premium'
OUTPUT = ROOT / 'dist/premium'
ABI = 'arm64-v8a'
# 仅记录公开证书指纹。换成原版、调试或新生成的证书都会导致已安装用户无法升级。
PREMIUM_CERT_SHA256 = '7fba6f520545ec647206c621c53fa7b6d12371845dd2e00b0581dfcc3bddf29c'


def next_revision(version, tags):
    # 原仓库和增强仓库的 Tag 各自独立，只有增强仓库已有同版 Tag 时才加修订号。
    pattern = re.compile(r'v' + re.escape(version) + r'(?:-r([1-9][0-9]*))?')
    previous = [int(match[1] or 0) for tag in tags if (match := pattern.fullmatch(tag))]
    return max(previous, default=-1) + 1


def release_info(config, revision):
    version = config['version']
    build = config['build_number'] + revision
    if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
        raise ValueError('version.toml 的版本必须为三段数字')
    if revision < 0 or not 1 <= build <= 2_100_000_000:
        raise ValueError('无效的修订号或 Android 构建号')
    suffix = f'-r{revision}' if revision else ''
    return {
        'version': version, 'build': str(build),
        'tag': f'v{version}{suffix}',
        'filename': f'UBAA-Premium-{version}{suffix}-{ABI}.apk',
    }


def verify_identity(badging, info):
    package = next((line for line in badging.splitlines() if line.startswith('package: ')), '')
    fields = dict(re.findall(r"(\w+)='([^']*)'", package))
    if f"native-code: '{ABI}'" not in badging.splitlines():
        raise ValueError(f'Premium APK 必须只包含 {ABI}')
    if (fields.get('name') != 'cn.edu.ubaa.premium' or fields.get('versionName') != info['version']
            or fields.get('versionCode') != info['build']
            or "application-label:'UBAA Premium'" not in badging.splitlines()
            or 'application-debuggable' in badging):
        raise ValueError('APK 的包名、显示名、版本、构建号或发布模式不符合 Premium 要求')


def verify_certificate(report, expected):
    schemes = re.findall(r'^Verified using (v[\d.]+) scheme .*: true$', report, re.MULTILINE)
    if not {'v2', 'v3'}.issubset(schemes):
        raise ValueError('Premium APK 必须通过首版所用的 v2 和 v3 签名校验')
    digests = re.findall(r'certificate SHA-256 digest: ([0-9a-fA-F]{64})$', report, re.MULTILINE)
    if ('Number of signers: 1' not in report.splitlines()
            or {digest.lower() for digest in digests} != {expected}):
        raise ValueError('APK 签名与 Premium 发布证书不一致')


def build(info):
    subprocess.run(['just', 'flutter', 'pub', 'get', '--enforce-lockfile'], cwd=APP, check=True)
    # 留空整组签名参数，防止本地 .env 里的普通版密钥进入编译。发布构建必须重新生成
    # 插件注册表，否则上一步 pub get 留下的 integration_test 会进入发布版 Java 代码。
    # Gradle 同时过滤依赖中预编译的其他 ABI，单设 Flutter target 无法排除这些库。
    environment = dict(os.environ, ANDROID_ABI=ABI, ANDROID_STORE_FILE='', ANDROID_STORE_PASSWORD='',
                       ANDROID_KEY_ALIAS='', ANDROID_KEY_PASSWORD='')
    subprocess.run([
        'just', 'flutter', 'build', 'apk', '--release',
        '--target-platform=android-arm64', '--dart-define=UBAA_PREMIUM_UPDATES=true',
        '--build-name=' + info['version'], '--build-number=' + info['build'],
    ], cwd=APP, env=environment, check=True)
    if not UNSIGNED.is_file():
        raise FileNotFoundError('未找到 Flutter 构建的 arm64-v8a APK')


def verify_notices(archive):
    for name in ('user-agreement.md', 'notices.txt'):
        asset = Path('packages/ubaa_app/assets/legal') / name
        if archive.read('assets/flutter_assets/' + asset.as_posix()) != (ROOT / asset).read_bytes():
            raise ValueError(f'APK 随附的 {name} 与发布提交不一致')


def verify_apk(apk, info, tools):
    subprocess.run(['bash', 'scripts/release/verify-flutter-artifact.sh', 'android-apk', apk, ABI],
                   cwd=ROOT, check=True)
    with zipfile.ZipFile(apk) as archive:
        verify_notices(archive)
        for library in ('libapp.so', 'libflutter.so', 'libubaa_flutter_bridge.so'):
            archive.getinfo(f'lib/{ABI}/{library}')
    badging = subprocess.check_output([tools / 'aapt2', 'dump', 'badging', apk], text=True)
    verify_identity(badging, info)
    subprocess.run([tools / 'zipalign', '-c', '-P', '16', '4', apk], check=True)
    report = subprocess.check_output([tools / 'apksigner', 'verify', '--verbose', '--print-certs', apk], text=True)
    verify_certificate(report, PREMIUM_CERT_SHA256)


def sign_aligned(tools, aligned, signed):
    # 沿用首版的 v2 和 v3 签名，将签名嵌入 APK，分发时无需单独的 v4 文件。
    subprocess.run([
        tools / 'apksigner', 'sign', '--ks', SIGNING / 'release.p12', '--ks-type', 'PKCS12',
        '--ks-key-alias', 'ubaa-premium', '--ks-pass', 'file:' + str(SIGNING / 'password'),
        '--v2-signing-enabled', 'true', '--v3-signing-enabled', 'true', '--v4-signing-enabled', 'false',
        '--out', signed, aligned,
    ], check=True)


def sign(info):
    tools = Path(os.environ['ANDROID_HOME']) / 'build-tools' / os.environ['ANDROID_BUILD_TOOLS']
    OUTPUT.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=OUTPUT) as folder:
        aligned = Path(folder) / 'aligned.apk'
        signed = Path(folder) / info['filename']
        subprocess.run([tools / 'zipalign', '-P', '16', '4', UNSIGNED, aligned], check=True)
        sign_aligned(tools, aligned, signed)
        verify_apk(signed, info, tools)
        with signed.open('rb') as stream:
            digest = hashlib.file_digest(stream, 'sha256').hexdigest()
        artifact = OUTPUT / signed.name
        signed.replace(artifact)
        artifact.with_suffix('.apk.sha256').write_text(f'{digest}  {artifact.name}\n')
    if os.environ.get('GITHUB_OUTPUT'):
        with Path(os.environ['GITHUB_OUTPUT']).open('a') as output:
            for key, value in info.items():
                print(f'{key}={value}', file=output)
            print(f'sha256={digest}', file=output)
    print(f"已验证 {artifact.name}，构建号 {info['build']}，SHA-256 {digest}")


def recover(config, tag, release, directory, tools):
    """只补传当前版本最新正式包。重新核对线上附件身份，不再生成或签署 APK。"""
    match = re.fullmatch(r'v' + re.escape(config['version']) + r'(?:-r([1-9][0-9]*))?', tag)
    if (not match or release['tag_name'] != tag or release['draft'] or release['prerelease']
            or len(release['assets']) != 1):
        raise ValueError('补传仅接受当前版本最新的单附件正式发布')
    info = release_info(config, int(match[1] or 0))
    asset = release['assets'][0]
    if asset['name'] != info['filename'] or asset['state'] != 'uploaded':
        raise ValueError('正式版附件名称或状态不符')
    apk = directory / info['filename']
    subprocess.run(['gh', 'release', 'download', tag, '--repo', 'StuHelper/UBAA-Premium',
                    '--pattern', info['filename'], '--output', apk], check=True)
    with apk.open('rb') as stream:
        digest = hashlib.file_digest(stream, 'sha256').hexdigest()
    if asset['digest'] != 'sha256:' + digest or asset['size'] != apk.stat().st_size:
        raise ValueError('正式版附件的摘要或大小不符')
    verify_apk(apk, info, tools)
    return {**info, 'sha256': digest}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('step', choices=('build', 'sign', 'recover'))
    parser.add_argument('revision', type=int, nargs='?', help='本地首次发包填 0，签名时沿用构建修订号')
    args = parser.parse_args()
    config = tomllib.loads((ROOT / 'version.toml').read_text())
    if args.step == 'recover':
        directory = Path(os.environ['RUNNER_TEMP'])
        tools = Path(os.environ['ANDROID_HOME']) / 'build-tools' / os.environ['ANDROID_BUILD_TOOLS']
        release = json.loads((directory / 'release.json').read_text())
        verified = recover(config, os.environ['TAG'], release, directory, tools)
        with Path(os.environ['GITHUB_OUTPUT']).open('a') as output:
            for key, value in verified.items():
                print(f'{key}={value}', file=output)
        return
    revision = args.revision
    if revision is None:
        if args.step != 'build' or os.environ.get('GITHUB_REPOSITORY') != 'StuHelper/UBAA-Premium':
            parser.error('请显式指定修订号，避免把本地原版 Tag 当成 Premium 的发布记录')
        tags = subprocess.check_output(['git', 'tag', '--list'], cwd=ROOT, text=True).splitlines()
        revision = next_revision(config['version'], tags)
    info = release_info(config, revision)
    if args.step == 'build':
        build(info)
        if os.environ.get('GITHUB_OUTPUT'):
            with Path(os.environ['GITHUB_OUTPUT']).open('a') as output:
                print(f'revision={revision}', file=output)
    else:
        sign(info)


if __name__ == '__main__':
    main()
