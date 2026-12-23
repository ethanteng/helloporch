import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("pick_simulator", Path(__file__).with_name("pick-simulator.py"))
pick_simulator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pick_simulator)

PREFIX = "com.apple.CoreSimulator.SimRuntime."


def devices(**runtimes):
    return {PREFIX + name.replace("_", "-"): [{"name": n, "udid": f"{name}/{n}"} for n in names]
            for name, names in runtimes.items()}


class PickSimulatorTests(unittest.TestCase):
    def pick(self, listed, kind="iPhone", sdk=(27, 2)):
        return pick_simulator.pick(listed, kind, sdk)[1]["udid"]

    def test_newest_ios_the_sdk_covers(self):
        listed = devices(iOS_27_3=["iPhone 18"], iOS_26_5=["iPhone 17"], iOS_27_2=["iPhone 18"], iOS_27_0=["iPhone 18"])
        self.assertEqual(self.pick(listed), "iOS_27_2/iPhone 18")

    def test_versions_compare_as_numbers(self):
        self.assertEqual(self.pick(devices(iOS_26_10=["iPhone 17"], iOS_26_9=["iPhone 17"])), "iOS_26_10/iPhone 17")

    def test_leaves_out_duo_and_its_runtime(self):
        listed = devices(iOS_27_2_iPhone19_4=["iPhone 18"], iOS_27_2=["iPhone Duo"], iOS_27_1=["iPhone Duo", "iPhone 18"])
        self.assertEqual(self.pick(listed), "iOS_27_1/iPhone 18")

    def test_skips_other_platforms_and_empty_runtimes(self):
        listed = devices(tvOS_27_2=["iPad TV"], iOS_27_2=[], iOS_27_1=["iPhone 18", "iPad Air"])
        self.assertEqual(self.pick(listed, "iPad"), "iOS_27_1/iPad Air")

    def test_prefers_the_13_inch_ipad_pro(self):
        listed = devices(iOS_27_2=["iPad mini", "iPad Pro 11-inch (M5)", "iPad Pro 13-inch (M5)"])
        self.assertEqual(self.pick(listed, "iPad"), "iOS_27_2/iPad Pro 13-inch (M5)")

    def test_only_newer_ios_takes_the_nearest(self):
        listed = devices(iOS_28_0=["iPhone 19"], iOS_27_3=["iPhone 18"])
        self.assertEqual(self.pick(listed), "iOS_27_3/iPhone 18")

    def test_none_available_fails(self):
        with self.assertRaises(SystemExit):
            self.pick(devices(iOS_27_2=["iPad Air"]))


if __name__ == "__main__":
    unittest.main()
