"""A very small web shop."""

PRICES = {"coffee": 12.50, "tea": 8.90, "cup": 6.00}


def total(basket):
    """Total of a basket such as {"coffee": 2}."""
    return sum(PRICES[name] * number for name, number in basket.items())


def show(basket):
    return f"Total: {total(basket):.2f}"


if __name__ == "__main__":
    print(show({"coffee": 1}))
