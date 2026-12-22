"""The same rule as spotTrick in js/scene.js: what kind of show a secret spot puts on, from what the place is."""
import re


def expected_trick(name):
    n = name.lower()
    if re.search(r"stream|creek|river|lagoon|pond|water|shore|beach", n):
        return "splash"
    if re.search(r"tree|palm|bamboo|branch|conifer|reeds|pine|banana|trunk|coffee|cecropia", n):
        return "shake"
    if re.search(r"bush|shrub|fern|flower|grass|leaves|heliconia|tussock", n):
        return "peek"
    return "twirl"
