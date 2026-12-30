import unittest

from shop import total


class ShopTest(unittest.TestCase):
    def test_total(self):
        self.assertAlmostEqual(total({"coffee": 2, "cup": 1}), 31.0)


if __name__ == "__main__":
    unittest.main()
