"""Prepare a local Xcode fixture for purchases without offer redemption."""
from pathlib import Path
import json

here = Path(__file__).resolve().parent
catalog = json.loads((here.parents[1] / "FamilyGuard.storekit").read_text(encoding="utf-8"))
group, = catalog["subscriptionGroups"]
plan, = group["subscriptions"]
assert plan["productID"] == "com.familyguard.pro.monthly"
assert plan["recurringSubscriptionPeriod"] == "P1M" and plan["displayPrice"] == "4.99"

# Use simulator-only IDs for the local StoreKit database. The SKU, price,
# duration, Family Sharing and localized descriptions come from the real plan.
group["id"] = plan["subscriptionGroupID"] = "12345678"
plan["internalID"] = "1234567890"
plan["codeOffers"] = []
catalog["settings"] = {"_locale": "en_US", "_storefront": "USA", "_failTransactionsEnabled": False}
catalog["version"] = {"major": 2, "minor": 0}
(here / "Monthly.storekit").write_text(json.dumps(catalog, ensure_ascii=False), encoding="utf-8")
