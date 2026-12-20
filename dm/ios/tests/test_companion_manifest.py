"""Companion 1.0.1 manifest: the package's originals (dock 102, the authored phone and DIY
pages, and the wide canvas with its rect_alt rectangles), and the generated interface."""
import json
from pathlib import Path
import sys
import unittest

REPO = Path(__file__).resolve().parents[3]
VENDOR = REPO / 'dm/third_party/eden_duo/acnh'
sys.path.insert(0, str(REPO / 'dm/ios/tools'))
import gen_companion


class CompanionManifestTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.manifest = json.loads((VENDOR / 'manifest.json').read_text())

    def test_wide_canvas_and_its_rect_alt_match_the_101_layout(self):
        m = self.manifest
        self.assertEqual((m['canvas_w'], m['canvas_h']), (1240, 1080))
        self.assertEqual(m['canvas_wide'], {'w': 1440, 'h': 1080})
        counts = {}
        for page in m['pages']:
            for w in page['widgets']:
                if 'rect_alt' not in w:
                    continue
                self.assertIsInstance(w['rect_alt'], list)
                self.assertEqual(len(w['rect_alt']), 4)
                self.assertTrue(all(isinstance(v, (int, float)) for v in w['rect_alt']))
                self.assertNotEqual(w['rect_alt'], w['rect'])
            counts[page['id']] = sum(1 for w in page['widgets'] if 'rect_alt' in w)
        self.assertEqual(counts, {'waiting': 36, 'map': 38, 'bag': 1553, 'critters': 38, 'diy': 39,
                                  'today': 91, 'phone': 186, 'version': 19, 'error': 11, 'title': 6})

    def test_the_101_package_keeps_its_authored_dock_phone_and_diy_pages(self):
        page = lambda pid: next(p for p in self.manifest['pages'] if p['id'] == pid)
        for pid in ('map', 'bag', 'critters', 'diy', 'today', 'phone'):
            docks = [w for w in page(pid)['widgets'] if w.get('src', '').startswith('module:acnh/ui/dock?')]
            self.assertEqual(len(docks), 2, pid)
            for dock in docks:
                self.assertEqual((dock['rect'][2], dock['rect'][3]), (1224, 102))
        phone = page('phone')['widgets']
        frames = [w for w in phone if str(w.get('src', '')).startswith('module:acnh/ui/phone/frame?')]
        self.assertEqual(len(frames), 2)
        self.assertEqual(frames[0]['rect'], [139, 24, 961, 940])
        self.assertEqual(frames[1]['rect'], [139, 16, 961, 940])
        self.assertEqual(len(page('diy')['widgets']), 839)
        # The two theme background cards the earlier local layout dropped are back.
        cards = [w for w in page('diy')['widgets']
                 if str(w.get('src', '')).startswith(('module:acnh/ui/card?w=1216', 'module:acnh/ui/panel/diy'))]
        self.assertEqual(len(cards), 2)
        waiting = page('waiting')['widgets']
        self.assertTrue(any(w.get('src_names') and w['src_names'][0] == 'module:acnh/bg/0/diy'
                            for w in waiting))

    def test_generated_interface_carries_the_wide_canvas(self):
        out = gen_companion.generate(VENDOR)
        self.assertEqual(out['canvas_wide'], {'w': 1440, 'h': 1080})
        self.assertIn('rect_alt', next(w for p in out['pages'] if p['id'] == 'phone'
                                       for w in p['widgets'] if w.get('on_tap') == 'theme.3'))
        self.assertIn('apple_flavor', out)


if __name__ == '__main__':
    unittest.main()
