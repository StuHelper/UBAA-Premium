"""Premium 的发包入口不能复用原版身份，也不能把上游同步变成一次发布。"""
import hashlib
import io
import zipfile
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from xml.etree import ElementTree

import yaml

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT))
ANDROID = ROOT / 'apps/ubaa_flutter/android/app'
NS = '{http://schemas.android.com/apk/res/android}'


def apk_workflow():
    return yaml.load((ROOT / '.github/workflows/premium-apk.yml').read_text(), Loader=yaml.BaseLoader)


class PremiumReleaseTest(unittest.TestCase):
    def test_离线许可副本随授权和第三方声明同步(self):
        from scripts.release import premium_notices
        self.assertEqual(premium_notices.OUTPUT.read_text(encoding='utf-8'), premium_notices.notices(),
                         '请执行 python3 scripts/release/premium_notices.py 更新离线许可副本')

    def test_签名包应附带发布提交的风险声明和许可全文(self):
        from scripts.release.premium_apk import verify_notices
        for changed in (None, 'user-agreement.md', 'notices.txt'):
            with self.subTest(changed=changed), zipfile.ZipFile(io.BytesIO(), 'w') as archive:
                for name in ('user-agreement.md', 'notices.txt'):
                    path = Path('packages/ubaa_app/assets/legal') / name
                    body = b'old' if changed == name else (ROOT / path).read_bytes()
                    archive.writestr('assets/flutter_assets/' + path.as_posix(), body)
                if changed:
                    with self.assertRaises(ValueError):
                        verify_notices(archive)
                else:
                    verify_notices(archive)

    def test_dev接收推送和目标为dev的PR并在本仓库执行夜间验收(self):
        workflows = ROOT / '.github/workflows'
        dev = yaml.load((workflows / 'dev.yml').read_text(), Loader=yaml.BaseLoader)
        for event in ('push', 'pull_request'):
            self.assertIn('dev', dev['on'][event]['branches'])
        nightly = yaml.load((workflows / 'dev-nightly.yml').read_text(), Loader=yaml.BaseLoader)
        self.assertIn('schedule', nightly['on'])
        self.assertEqual(nightly['permissions'], {'contents': 'read', 'actions': 'read'})
        verify = nightly['jobs']['verify']
        self.assertEqual(verify['uses'], 'StuHelper/UBAA-Premium/.github/workflows/ci.yml@dev')
        self.assertEqual(verify['with']['checkout_ref'], '${{ needs.prepare.outputs.sha }}')

    def test_启动器区分普通版并支持两种图标(self):
        app = ElementTree.parse(ANDROID / 'src/main/AndroidManifest.xml').find('application')
        self.assertEqual(app.get(NS + 'label'), 'UBAA Premium')
        self.assertEqual(app.get(NS + 'icon'), app.get(NS + 'roundIcon'))
        icon = app.get(NS + 'icon').removeprefix('@mipmap/')
        res = ANDROID / 'src/main/res'
        legacy = ElementTree.parse(res / f'mipmap-anydpi/{icon}.xml')
        adaptive = ElementTree.parse(res / f'mipmap-anydpi-v26/{icon}.xml')
        self.assertEqual(adaptive.find('background').get(NS + 'drawable'), '@color/premium_black')
        self.assertEqual(adaptive.find('monochrome').get(NS + 'drawable'), '@mipmap/ic_launcher_foreground')
        foreground = adaptive.find('foreground').get(NS + 'drawable')
        self.assertIn(foreground, [item.get(NS + 'drawable') for item in legacy.findall('item')])
        wordmark = ElementTree.parse(res / (foreground.removeprefix('@') + '.xml')).getroot()
        self.assertEqual(wordmark.get(NS + 'src'), '@mipmap/ic_launcher_foreground')
        self.assertEqual(wordmark.get(NS + 'tint'), '@color/premium_gold')

    def test_只在手动选择增强版主线时签名并按需发布(self):
        workflow = apk_workflow()
        self.assertEqual(list(workflow['on']), ['workflow_dispatch'])
        self.assertEqual(workflow['permissions'], {'contents': 'read'})
        self.assertEqual(set(workflow['jobs']), {'build', 'sign', 'install', 'publish', 'recover', 'bhpan', 'announce'})
        install = workflow['jobs']['install']
        build, sign, publish = (workflow['jobs'][name] for name in ('build', 'sign', 'publish'))
        self.assertEqual(build['if'], "github.repository == 'StuHelper/UBAA-Premium' && github.ref == 'refs/heads/main' && inputs.existing_tag == ''")
        for job in (build, install, publish):
            self.assertNotIn('environment', job)
        for previous, job, source in [('build', build, sign), ('sign', sign, install), ('sign', sign, publish)]:
            upload = next(step for step in job['steps'] if step.get('uses', '').startswith('actions/upload-artifact@'))
            download = next(step for step in source['steps'] if step.get('uses', '').startswith('actions/download-artifact@'))
            self.assertEqual(job['outputs']['artifact'], '${{ steps.' + upload['id'] + '.outputs.artifact-id }}')
            self.assertEqual(download['with']['artifact-ids'], '${{ needs.' + previous + '.outputs.artifact }}')
        self.assertEqual(sign['needs'], 'build')
        self.assertEqual(sign['environment'], 'premium-android')
        bindings = [
            (name, node.get('id'), key, value)
            for name, job in [('workflow', workflow), *workflow['jobs'].items()]
            for node in [job, *job.get('steps', [])]
            for key, value in node.get('env', {}).items()
            if 'secrets.' in value
        ]
        self.assertCountEqual(bindings, [
            ('sign', 'sign', key, '${{ secrets.' + key + ' }}')
            for key in ('PREMIUM_ANDROID_KEYSTORE_BASE64', 'PREMIUM_ANDROID_STORE_PASSWORD')
        ] + [
            ('bhpan', 'upload', key, '${{ secrets.' + key + ' }}')
            for key in ('PREMIUM_BHPAN_USERNAME', 'PREMIUM_BHPAN_PASSWORD')
        ])
        self.assertEqual(install['needs'], 'sign')
        self.assertEqual(install.get('strategy', {}).get('matrix', {}).get('api'), ['30', '36', '37.0'])
        check = next(step['env'] for step in install['steps'] if 'ANDROID_TEST_API' in step.get('env', {}))
        self.assertEqual(check['ANDROID_TEST_API'], '${{ matrix.api }}')
        self.assertEqual(check['APK'], '${{ needs.sign.outputs.filename }}')
        self.assertEqual(check['BUILD'], '${{ needs.sign.outputs.build }}')
        self.assertEqual(set(publish['needs']), {'sign', 'install'})
        self.assertEqual(publish['if'], 'inputs.publish')
        self.assertEqual(publish['permissions'], {'contents': 'write'})
        release = next(step['env'] for step in publish['steps'] if 'TAG' in step.get('env', {}))
        self.assertEqual(release['TAG'], '${{ needs.sign.outputs.tag }}')
        self.assertEqual(release['APK'], '${{ needs.sign.outputs.filename }}')

    def test_只发布签名APK且等长损坏时停止发布(self):
        steps = apk_workflow()['jobs']['publish']['steps']
        publish = next(step['run'] for step in steps if 'TAG' in step.get('env', {}))
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'UBAA-Premium-2.3.0-r1-arm64-v8a.apk'
            apk.write_bytes(b'abc')
            digest = hashlib.sha256(apk.read_bytes()).hexdigest()
            apk.with_suffix('.apk.sha256').write_text(f'{digest}  {apk.name}\n')
            env = {'PATH': '/usr/bin:/bin', 'APK': apk.name, 'TAG': 'v2.3.0-r1',
                   'GITHUB_REPOSITORY': 'StuHelper/UBAA-Premium', 'GITHUB_SHA': 'c' * 40}
            calls = Path(folder) / 'gh.args'

            def dry_run():
                command = 'gh() { printf "%s\\0" "$@" >> gh.args; }\n' + publish
                return subprocess.run(['bash', '-eo', 'pipefail', '-c', command], cwd=folder, env=env,
                                      check=False, capture_output=True, text=True, input='', timeout=5)
            result = dry_run()
            self.assertEqual(result.returncode, 0, result.stderr)
            args = calls.read_text().removesuffix('\0').split('\0')
            self.assertEqual(args[:2], ['release', 'create'])
            self.assertIn(env['TAG'], args)
            attachments = {file.name for file in apk.parent.iterdir() if file != calls}
            self.assertEqual([arg for i, arg in enumerate(args) if arg in attachments
                              and args[i - 1] != '--notes-file'], [apk.name])
            self.assertEqual(args[args.index('--repo') + 1], env['GITHUB_REPOSITORY'])
            self.assertEqual(args[args.index('--target') + 1], env['GITHUB_SHA'])
            self.assertIn('--latest', args)
            notes = (Path(folder) / args[args.index('--notes-file') + 1]).read_text()
            root = f"https://github.com/{env['GITHUB_REPOSITORY']}"
            self.assertIn(f"{root}/archive/{env['GITHUB_SHA']}.zip", notes)
            self.assertIn(f"{root}/blob/{env['GITHUB_SHA']}/LICENSE", notes)
            self.assertIn('直接扣款', notes)
            self.assertNotIn(digest, calls.read_text())
            calls.unlink()
            apk.write_bytes(b'a\x00c')
            corrupt = dry_run()
            self.assertNotEqual(corrupt.returncode, 0)
            self.assertFalse(calls.exists())

    def test_云盘只接收已发布且与签名摘要一致的单一附件(self):
        jobs = apk_workflow()['jobs']
        job = jobs['bhpan']
        self.assertEqual(job['environment'], 'premium-bhpan')
        self.assertEqual(job['permissions'], {'contents': 'read'})
        self.assertEqual(set(job['needs']), {'sign', 'publish', 'recover'})
        base = "github.repository == 'StuHelper/UBAA-Premium' && github.ref == 'refs/heads/main'"
        self.assertEqual(jobs['recover']['if'], base + " && inputs.publish && inputs.bhpan && inputs.existing_tag != ''")
        self.assertNotIn('environment', jobs['recover'])
        self.assertEqual(job['if'], "!cancelled() && " + base + " && inputs.publish && inputs.bhpan && "
                         "((inputs.existing_tag == '' && needs.publish.result == 'success') || "
                         "(inputs.existing_tag != '' && needs.recover.result == 'success'))")
        self.assertEqual(set(jobs['announce']['needs']), {'sign', 'recover', 'bhpan'})
        self.assertEqual(jobs['announce']['if'], "!cancelled() && needs.bhpan.result == 'success'")
        self.assertNotIn('environment', jobs['announce'])
        self.assertEqual(job['env']['SHA256'], '${{ needs.sign.outputs.sha256 || needs.recover.outputs.sha256 }}')
        steps = {step.get('id'): step.get('run') for step in job['steps']}
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'UBAA-Premium-2.4.2-arm64-v8a.apk'
            env = {'PATH': '/usr/bin:/bin', 'TAG': 'v2.4.2', 'APK': apk.name, 'BUILD': '2420',
                   'GITHUB_REPOSITORY': 'StuHelper/UBAA-Premium', 'RUNNER_TEMP': folder,
                   'SHA256': hashlib.sha256(b'abc').hexdigest(), 'PUBLISHED': 'v2.4.2', 'DATA': 'abc'}
            fake = """gh() {
                case "$2" in
                    view) echo "$PUBLISHED" ;;
                    download) printf %s "$DATA" > "${!#}" ;;
                    *) exit 2 ;;
                esac
            }
            """

            def run(step, **changes):
                return subprocess.run(['bash', '-eo', 'pipefail', '-c', fake + steps[step]], cwd=folder,
                                      env=env | changes, capture_output=True, timeout=5)

            self.assertNotEqual(run('published', PUBLISHED='').returncode, 0)
            self.assertNotEqual(run('published', APK='other.apk').returncode, 0)
            self.assertFalse(apk.exists())
            self.assertNotEqual(run('published', DATA='xyz').returncode, 0)
            self.assertEqual(run('published').returncode, 0)
            uploader = Path(folder) / 'target/debug/bhpan-publish'
            uploader.parent.mkdir(parents=True)
            uploader.write_text('''#!/bin/bash
set -eu
[[ "$1" == --premium-apk && "$2" == "$TAG" && "$3" == "$BUILD" && "$4" == "$RUNNER_TEMP/$APK" && "$5" == "$SHA256" ]]
[[ "$(stat -c %a "$UBAA_PUBLISH_STATE")" == 700 ]]
touch "$UBAA_PUBLISH_STATE/session"
exit 42
''')
            uploader.chmod(0o700)
            self.assertEqual(run('upload').returncode, 42)
            self.assertEqual(list(Path(folder).glob('premium-bhpan.*')), [])

    def test_云盘确认后才补充更新标记且不丢失原有发布说明(self):
        import json
        script = apk_workflow()['jobs']['announce']['steps'][0]['run']
        with tempfile.TemporaryDirectory() as folder:
            env = {'PATH': '/usr/bin:/bin', 'TAG': 'v2.4.2', 'BUILD': '2420', 'SHARE': 'demo',
                   'GITHUB_REPOSITORY': 'StuHelper/UBAA-Premium', 'SHA256': 'ab' * 32,
                   'APK': 'UBAA-Premium-2.4.2-arm64-v8a.apk'}
            data = {'tag_name': 'v2.4.2', 'draft': False, 'prerelease': False, 'body': '源码和许可',
                    'assets': [{'name': env['APK'], 'digest': 'sha256:' + env['SHA256'], 'state': 'uploaded'}]}
            fake = 'gh() { if [[ "$1" == api ]]; then cat input; else cp "${!#}" result; fi; }\n'

            def announce():
                (Path(folder) / 'input').write_text(json.dumps(data))
                return subprocess.run(['bash', '-eo', 'pipefail', '-c', fake + script], cwd=folder, env=env,
                                      capture_output=True, timeout=5)

            result = Path(folder) / 'result'
            self.assertEqual(announce().returncode, 0)
            self.assertIn('源码和许可', result.read_text())
            self.assertIn('<!-- premium-bhpan-v1:2420:demo -->', result.read_text())
            data['body'] = result.read_text()
            result.unlink()
            self.assertEqual(announce().returncode, 0)
            self.assertFalse(result.exists())
            data['assets'][0]['digest'] = 'sha256:' + 'cd' * 32
            self.assertNotEqual(announce().returncode, 0)
            self.assertFalse(result.exists())

    def test_仅补传当前正式包且重验签名和摘要(self):
        from scripts.release import premium_apk
        config = {'version': '2.4.2', 'build_number': 2420}
        tag = 'v2.4.2-r1'
        expected = premium_apk.release_info(config, 1)
        digest = hashlib.sha256(b'abc').hexdigest()
        file = {'name': expected['filename'], 'size': 3, 'state': 'uploaded', 'digest': 'sha256:' + digest}
        release = {'tag_name': tag, 'draft': False, 'prerelease': False, 'assets': [file]}
        with tempfile.TemporaryDirectory() as folder, patch.object(premium_apk.subprocess, 'run') as run, \
                patch.object(premium_apk, 'verify_apk') as verify:
            directory = Path(folder)
            apk = directory / file['name']
            apk.write_bytes(b'abc')

            def recover(metadata):
                return premium_apk.recover(config, tag, metadata, directory, Path('tools'))

            for invalid in [{'draft': True}, {'prerelease': True}, {'tag_name': 'v2.4.2'},
                            {'assets': [file, file]}, {'assets': [file | {'name': 'debug.apk'}]}]:
                with self.assertRaises(ValueError):
                    recover(release | invalid)
            run.assert_not_called()
            self.assertEqual(recover(release), expected | {'sha256': digest})
            self.assertEqual(run.call_args.args[0][:4], ['gh', 'release', 'download', tag])
            verify.assert_called_once_with(apk, expected, Path('tools'))
            verify.side_effect = ValueError('签名不匹配')
            with self.assertRaisesRegex(ValueError, '签名不匹配'):
                recover(release)
            apk.write_bytes(b'xyz')
            with self.assertRaisesRegex(ValueError, '摘要'):
                recover(release)

    def test_首发完全对齐上游版本和构建号(self):
        from scripts.release.premium_apk import release_info
        config = {'version': '2.4.0', 'build_number': 2401}
        self.assertEqual(release_info(config, 0), {
            'tag': 'v2.4.0', 'version': '2.4.0', 'build': '2401',
            'filename': 'UBAA-Premium-2.4.0-arm64-v8a.apk',
        })
        for revision in (-1, 2_100_000_000):
            with self.assertRaises(ValueError):
                release_info(config, revision)

    def test_同版本再发只递增修订号和构建号(self):
        from scripts.release.premium_apk import next_revision, release_info
        config = {'version': '2.3.0', 'build_number': 2300}
        tags = ['v2.2.0', 'v2.2.0-r11', 'v2.3.0-beta', 'v2.3.01']
        self.assertEqual(next_revision('2.3.0', tags), 0)
        tags.append('v2.3.0')
        self.assertEqual(next_revision('2.3.0', tags), 1)
        tags.extend(['v2.3.0-r1', 'v2.3.0-r3'])
        revision = next_revision('2.3.0', tags)
        self.assertEqual(revision, 4)
        info = release_info(config, revision)
        self.assertEqual((info['tag'], info['version'], info['build']), ('v2.3.0-r4', '2.3.0', '2304'))
        self.assertEqual(info['filename'], 'UBAA-Premium-2.3.0-r4-arm64-v8a.apk')

    def test_发布构建重新生成插件注册表并隔离普通版签名(self):
        from scripts.release import premium_apk
        with patch.object(premium_apk.subprocess, 'run') as run, patch.object(Path, 'is_file', return_value=True):
            premium_apk.build({'version': '2.3.0', 'build': '2300'})
        args, options = run.call_args
        self.assertEqual(args[0][:5], ['just', 'flutter', 'build', 'apk', '--release'])
        self.assertNotIn('--no-pub', args[0])
        for key in ('UBAA_APP_SERVICE_URL', 'UBAA_DISTRIBUTION_CHANNEL'):
            self.assertFalse(any(key in arg for arg in args[0]))
        self.assertIn('--dart-define=UBAA_PREMIUM_UPDATES=true', args[0])
        self.assertIn('--build-number=2300', args[0])
        self.assertIn('--target-platform=android-arm64', args[0])
        self.assertEqual(options['env']['ANDROID_ABI'], 'arm64-v8a')
        for name in ('STORE_FILE', 'STORE_PASSWORD', 'KEY_ALIAS', 'KEY_PASSWORD'):
            self.assertEqual(options['env']['ANDROID_' + name], '')

    def test_拒绝普通版和错误版本或调试包(self):
        from scripts.release.premium_apk import verify_identity
        info = {'version': '2.3.0', 'build': '2301'}
        badging = ("package: name='cn.edu.ubaa.premium' versionCode='2301' versionName='2.3.0'\n"
                   "application-label:'UBAA Premium'\nnative-code: 'arm64-v8a'\n")
        verify_identity(badging, info)
        for invalid in (badging.replace('.premium', ''), badging.replace('.premium', '.premium.debug'),
                        badging.replace('2301', '2302'),
                        badging.replace('2.3.0', '2.4.0'), badging.replace(' Premium', ''),
                        badging + 'application-debuggable\n',
                        badging.replace("arm64-v8a", "x86_64"),
                        badging.replace("arm64-v8a", "arm64-v8a' 'armeabi-v7a")):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                verify_identity(invalid, info)

    def test_缺少证书或签署者不符时禁止发布(self):
        from scripts.release.premium_apk import verify_certificate
        certificate = 'a1' * 32
        report = ('Verified using v2 scheme (APK Signature Scheme v2): true\n'
                  'Verified using v3 scheme (APK Signature Scheme v3): true\n'
                  f'Number of signers: 1\nV3.0 Signer: certificate SHA-256 digest: {certificate}\n')
        verify_certificate(report, certificate)
        for invalid, expected in [('', certificate), (report, ''), (report, 'b2' * 32),
                                  (report.replace('signers: 1', 'signers: 2'), certificate),
                                  (report.replace('v2): true', 'v2): false'), certificate),
                                  (report.replace('v3): true', 'v3): false'), certificate)]:
            with self.assertRaises(ValueError):
                verify_certificate(invalid, expected)

    def test_沿用增强版首发密钥及v2和v3签名(self):
        from scripts.release import premium_apk
        with patch.object(premium_apk.subprocess, 'run') as run:
            premium_apk.sign_aligned(Path('tools'), Path('aligned.apk'), Path('signed.apk'))
        command = run.call_args.args[0]
        for version, enabled in [(2, 'true'), (3, 'true'), (4, 'false')]:
            self.assertEqual(command[command.index(f'--v{version}-signing-enabled') + 1], enabled)
        self.assertIn(premium_apk.SIGNING / 'release.p12', command)
        self.assertEqual(command[command.index('--ks-key-alias') + 1], 'ubaa-premium')


class PremiumInstallTest(unittest.TestCase):
    def setUp(self):
        from scripts.lib.environment import read_values
        self.tools = read_values(ROOT / 'scripts/tools/versions.env')['ANDROID_CMDLINE_TOOLS']
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for name, body in {
            'cmdline-tools/latest/bin/sdkmanager': 'printf "%s\\n" "$@" > sdk-image',
            f'cmdline-tools/{self.tools}/bin/avdmanager': '''
read -r answer
echo "target=android-${FAKE_TARGET:-$ANDROID_TEST_API}" > "$ANDROID_AVD_HOME/premium.ini"''',
            'emulator/emulator': '''
echo "$FAKE_DIAGNOSTIC" >&2
: > started
if [ "$FAKE_BOOT" = crash ]; then exit 7; fi
exec /bin/sleep 30''',
            # 省去轮询间隔。模拟器进程用绝对路径调用真正的 sleep，直到退出清理。
            'sleep': 'exit 0',
            'platform-tools/adb': '''
test "$1 $2" = "-s emulator-5554" || exit 1
shift 2
case "$*" in
  "shell getprop sys.boot_completed") if [ -z "$FAKE_BOOT" ]; then echo 1; else echo 0; fi ;;
  "shell getprop ro.build.version.sdk") echo "${FAKE_SDK:-37}" ;;
  "shell getprop ro.product.cpu.abilist") echo x86_64,arm64-v8a ;;
  "shell dumpsys package cn.edu.ubaa.premium")
    echo "versionCode=2301 minSdk=24 targetSdk=37"
    echo "primaryCpuAbi=arm64-v8a" ;;
  "shell pm path cn.edu.ubaa.premium") exit 0 ;;
  "uninstall cn.edu.ubaa.premium"|install*) { printf '%s\\0' "$@"; echo; } >> installs ;;
  *) exit 1 ;;
esac''',
        }.items():
            binary = self.root / name
            binary.parent.mkdir(parents=True, exist_ok=True)
            binary.write_text('#!/bin/sh\n' + body + '\n')
            binary.chmod(0o755)
        (self.root / 'current.apk').touch()
        (self.root / 'previous.apk').touch()

    def check(self, build='2301', **overrides):
        script = ROOT / 'scripts/release/premium-install.sh'
        env = {'ANDROID_HOME': str(self.root), 'RUNNER_TEMP': str(self.root), 'PATH': f'{self.root}:/usr/bin:/bin',
               'ANDROID_TEST_API': '37.0', 'GITHUB_ACTIONS': 'true', 'RUNNER_ENVIRONMENT': 'github-hosted'}
        return subprocess.run(['bash', script, 'current.apk', build], cwd=self.root, env=env | overrides,
                              check=False, capture_output=True, text=True, timeout=10)

    def test_拒绝在非托管环境运行安装校验(self):
        for env in ({'GITHUB_ACTIONS': 'false'}, {'RUNNER_ENVIRONMENT': 'self-hosted'}):
            with self.subTest(env=env):
                self.assertNotEqual(self.check(**env).returncode, 0)
                self.assertFalse((self.root / 'sdk-image').exists())

    def test_模拟器启动失败或超时不安装也不泄露原始诊断(self):
        for boot in ('crash', 'timeout'):
            with self.subTest(boot=boot):
                marker = f'synthetic-emulator-stderr-{boot}'
                result = self.check(FAKE_BOOT=boot, FAKE_DIAGNOSTIC=marker)
                self.assertNotEqual(result.returncode, 0)
                self.assertTrue((self.root / 'started').is_file())
                (self.root / 'started').unlink()
                self.assertFalse((self.root / 'installs').exists())
                self.assertTrue(result.stderr.strip())
                self.assertNotIn(marker, result.stdout + result.stderr)
                for path in self.root.rglob('*'):
                    if path.is_file():
                        self.assertNotIn(marker.encode(), path.read_bytes(), path.name)

    def test_安装检查验证新装和保留数据升级并拦截错误构建号(self):
        self.assertGreaterEqual(int(self.tools.split('.')[0]), 20)
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)
        packages = (self.root / 'sdk-image').read_text().splitlines()
        self.assertIn('system-images;android-37.0;google_apis;x86_64', packages)
        self.assertIn(f'cmdline-tools;{self.tools}', packages)
        operations = []
        for line in (self.root / 'installs').read_text().splitlines():
            action, *options, target = line.removesuffix('\0').split('\0')
            operations.append((action, set(options), target))
        self.assertEqual(operations, [
            ('install', {'--no-streaming'}, 'current.apk'),
            ('uninstall', set(), 'cn.edu.ubaa.premium'),
            ('install', {'--no-streaming'}, str(self.root / 'previous.apk')),
            ('install', {'--no-streaming', '-r'}, 'current.apk'),
        ])
        self.assertNotEqual(self.check('2302').returncode, 0)
        self.assertNotEqual(self.check(FAKE_TARGET='0').returncode, 0)
        self.assertNotEqual(self.check(ANDROID_TEST_API='36').returncode, 0)
        for api in ('30', '36'):
            self.assertEqual(self.check(ANDROID_TEST_API=api, FAKE_SDK=api).returncode, 0)


if __name__ == '__main__':
    unittest.main()
