"""Premium 的发包入口不能复用原版身份，也不能把上游同步变成一次发布。"""
from pathlib import Path
import re
import sys
import unittest
from unittest.mock import patch
from xml.etree import ElementTree

import yaml

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT))
ANDROID = ROOT / 'apps/ubaa_flutter/android/app'
NS = '{http://schemas.android.com/apk/res/android}'


class PremiumReleaseTest(unittest.TestCase):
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
        workflow = yaml.load((ROOT / '.github/workflows/premium-apk.yml').read_text(), Loader=yaml.BaseLoader)
        self.assertEqual(list(workflow['on']), ['workflow_dispatch'])
        self.assertEqual(workflow['permissions'], {'contents': 'read'})
        self.assertEqual(set(workflow['jobs']), {'build', 'sign', 'publish'})
        build, sign, publish = (workflow['jobs'][name] for name in ('build', 'sign', 'publish'))
        self.assertEqual(build['if'], "github.repository == 'StuHelper/UBAA-Premium' && github.ref == 'refs/heads/main'")
        self.assertNotIn('secrets.', str(build))
        for previous, job, source in [('build', build, sign), ('sign', sign, publish)]:
            upload = next(step for step in job['steps'] if step.get('uses', '').startswith('actions/upload-artifact@'))
            download = next(step for step in source['steps'] if step.get('uses', '').startswith('actions/download-artifact@'))
            self.assertEqual(job['outputs']['artifact'], '${{ steps.' + upload['id'] + '.outputs.artifact-id }}')
            self.assertEqual(download['with']['artifact-ids'], '${{ needs.' + previous + '.outputs.artifact }}')
        self.assertEqual(sign['needs'], 'build')
        self.assertEqual(sign['environment'], 'premium-android')
        self.assertEqual(set(re.findall(r'secrets\.(\w+)', str(workflow))),
                         {'PREMIUM_ANDROID_KEYSTORE_BASE64', 'PREMIUM_ANDROID_STORE_PASSWORD'})
        self.assertEqual(publish['needs'], 'sign')
        self.assertEqual(publish['if'], 'inputs.publish')
        self.assertEqual(publish['permissions'], {'contents': 'write'})
        self.assertNotIn('secrets.', str(publish))
        self.assertIn('gh release create', str(publish))
        self.assertNotRegex(str(workflow), r'release-production|scripts/(server|release/stores)/|appgallery|app-store')

    def test_首发完全对齐上游版本和构建号(self):
        from scripts.release.premium_apk import release_info
        config = {'version': '2.3.0', 'build_number': 2300}
        self.assertEqual(release_info(config, 0), {
            'tag': 'v2.3.0', 'version': '2.3.0', 'build': '2300',
            'filename': 'UBAA-Premium-2.3.0.apk',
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
        self.assertEqual(info['filename'], 'UBAA-Premium-2.3.0-r4.apk')

    def test_发布构建重新生成插件注册表并隔离普通版签名(self):
        from scripts.release import premium_apk
        with patch.object(premium_apk.subprocess, 'run') as run, patch.object(Path, 'is_file', return_value=True):
            premium_apk.build({'version': '2.3.0', 'build': '2300'})
        args, options = run.call_args
        self.assertEqual(args[0][:5], ['just', 'flutter', 'build', 'apk', '--release'])
        self.assertNotIn('--no-pub', args[0])
        self.assertIn('--build-number=2300', args[0])
        for name in ('STORE_FILE', 'STORE_PASSWORD', 'KEY_ALIAS', 'KEY_PASSWORD'):
            self.assertEqual(options['env']['ANDROID_' + name], '')

    def test_拒绝普通版和错误版本或调试包(self):
        from scripts.release.premium_apk import verify_identity
        info = {'version': '2.3.0', 'build': '2301'}
        badging = ("package: name='cn.edu.ubaa.premium' versionCode='2301' versionName='2.3.0'\n"
                   "application-label:'UBAA Premium'\n")
        verify_identity(badging, info)
        for invalid in (badging.replace('.premium', ''), badging.replace('2301', '2302'),
                        badging.replace('2.3.0', '2.4.0'), badging.replace(' Premium', ''),
                        badging + 'application-debuggable\n'):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                verify_identity(invalid, info)

    def test_缺少证书或签署者不符时禁止发布(self):
        from scripts.release.premium_apk import verify_certificate
        certificate = 'a1' * 32
        report = f'Number of signers: 1\nV2 Signer: certificate SHA-256 digest: {certificate}\n'
        verify_certificate(report, certificate)
        for invalid, expected in [('', certificate), (report, ''), (report, 'b2' * 32),
                                  (report.replace('signers: 1', 'signers: 2'), certificate)]:
            with self.assertRaises(ValueError):
                verify_certificate(invalid, expected)


if __name__ == '__main__':
    unittest.main()
