"""Explain, line by line, how a trip's total changes under a proposed plan.

Pure function: the trip and items are plain dicts in Roam's TripView and
ItemView shape, the same as build_ledger. They are read, never changed.
cost_cents may be None for a cost nobody knows yet; it stays unknown and is
never counted as 0. Bad input raises ValueError.

The rules: an unpaid item that is replaced or removed leaves the total; a
paid one stays in it, because the money has been spent; a possible refund is
shown but never subtracted until it is received. A transport or stay that is
booked but not paid makes the total unknown, because cancelling it may cost a
fee. Backup plans does the same; Replan currently drops its cost instead.
"""
import from budget.models {
    CostBreakdown, CostChangeLine, COST_CHANGE_CONTRACT_VERSION, COMMITTED_BOOKING_CATEGORIES
}
import from budget.ledger { _is_whole_number }

def _cents_or_unknown(value: any, label: str) -> int | None {
    if value is None {
        return None;
    }
    if not _is_whole_number(value) or value < 0 {
        raise ValueError(label + " must be a whole, non-negative number of cents, or unknown");
    }
    return value;
}

def _check_trip(trip: dict[str, any]) -> None {
    if not str(trip.get("id", "")).strip() {
        raise ValueError("The trip needs an id");
    }
    if not str(trip.get("currency", "")).strip() {
        raise ValueError("The trip needs a currency");
    }
}

"""Check one list of items and return them by id, in input order."""
def _items_by_id(items: list[dict[str, any]], trip: dict[str, any], which: str) -> dict[str, dict[str, any]] {
    result: dict[str, dict[str, any]] = {};
    for item in items {
        item_id = str(item.get("id", ""));
        if not item_id.strip() {
            raise ValueError("Each " + which + " item needs an id");
        }
        if item.get("trip_id") != trip["id"] {
            raise ValueError("Item " + item_id + " belongs to a different trip");
        }
        if item_id in result {
            raise ValueError("Item " + item_id + " is listed more than once in the " + which + " plan");
        }
        _cents_or_unknown(item.get("cost_cents"), "The cost of item " + item_id);
        # Roam items carry no currency of their own. If one does, it must match the trip.
        if "currency" in item and item["currency"] != trip["currency"] {
            raise ValueError("Item " + item_id + " is in " + str(item["currency"]) + " but the trip is in "
                + str(trip["currency"]) + "; mixing currencies needs an exchange-rate record");
        }
        result[item_id] = item;
    }
    return result;
}

"""True when the proposed item is a different purchase: a new title, a new cost,
or a paid item that is now unpaid. Replan marks every replacement unpaid, even
one with the same title and price, and keeps the old payment.

An item that only moves to a new time costs the same, so it gets no line.
"""
def _is_replaced(before: dict[str, any], after: dict[str, any]) -> bool {
    if before["title"] != after["title"] {
        return True;
    }
    if before.get("cost_cents") != after.get("cost_cents") {
        return True;
    }
    return bool(before.get("paid")) and not after.get("paid");
}

"""A confirmed transport or stay booking that is not paid yet, as the budget ledger counts it.

Leaving it may cost a cancellation fee, so its saving is unknown until its terms are known.
"""
def _is_booked_unpaid(item: dict[str, any]) -> bool {
    if item.get("paid") {
        return False;
    }
    return item.get("category") in COMMITTED_BOOKING_CATEGORIES and bool(item.get("done"));
}

def _negative(cents: int | None) -> int | None {
    if cents is None {
        return None;
    }
    return -cents;
}

def _added_line(item: dict[str, any]) -> CostChangeLine {
    cost = item.get("cost_cents");
    note = "New cost, added to the total.";
    if cost is None {
        note = "Cost unknown, so the total is only known to be at least the amount shown.";
    }
    return CostChangeLine(kind="added", item_id=item["id"], title=item["title"],
        amount_cents=cost, change_cents=cost, note=note);
}

"""Lines for an original item that leaves the plan, whether replaced or removed."""
def _leaving_lines(item: dict[str, any], refund_estimates: dict[str, any]) -> list[CostChangeLine] {
    cost = item.get("cost_cents");
    if _is_booked_unpaid(item) {
        return [CostChangeLine(kind="removed", item_id=item["id"], title=item["title"],
            amount_cents=cost, change_cents=None,
            note="Booked but not paid. Its cancellation terms are needed to know what leaving it saves.")];
    }
    if not item.get("paid") {
        note = "Not paid yet, so its planned cost leaves the total.";
        if cost is None {
            note = "Not paid yet, but its planned cost is unknown.";
        }
        return [CostChangeLine(kind="removed", item_id=item["id"], title=item["title"],
            amount_cents=cost, change_cents=_negative(cost), note=note)];
    }
    refund = refund_estimates.get(item["id"]);
    refund_note = "Refund unknown. Nothing is subtracted.";
    if refund is not None {
        refund_note = "Possible refund. It is not subtracted until it is received.";
    }
    return [
        CostChangeLine(kind="kept_paid", item_id=item["id"], title=item["title"],
            amount_cents=cost, change_cents=0, note="Already paid, so it stays in the total."),
        CostChangeLine(kind="refund", item_id=item["id"], title=item["title"],
            amount_cents=refund, change_cents=0, note=refund_note)
    ];
}

def _check_refund_estimates(refund_estimates: dict[str, any], paid_leaving: dict[str, dict[str, any]]) -> None {
    for item_id in refund_estimates {
        if item_id not in paid_leaving {
            raise ValueError("A refund estimate was given for " + str(item_id)
                + ", which is not a paid item being replaced or removed");
        }
        refund = _cents_or_unknown(refund_estimates[item_id], "The refund estimate for " + item_id);
        paid = paid_leaving[item_id].get("cost_cents");
        if refund is not None and paid is not None and refund > paid {
            raise ValueError("The refund estimate for " + item_id + " is more than was paid");
        }
    }
}

def _fee_line(fee: dict[str, any], index: int) -> CostChangeLine {
    title = fee.get("title");
    if not isinstance(title, str) or not title.strip() {
        raise ValueError("Each fee needs a title");
    }
    cost = _cents_or_unknown(fee.get("cost_cents"), "Fee " + str(index + 1));
    note = "Fee, added to the total.";
    if cost is None {
        note = "Fee amount unknown, so the total is only known to be at least the amount shown.";
    }
    return CostChangeLine(kind="fee", item_id=str(fee.get("item_id", "")), title=title,
        amount_cents=cost, change_cents=cost, note=note);
}

def _refund_note(paid_leaving: dict[str, dict[str, any]]) -> str {
    if not paid_leaving {
        return "";
    }
    titles: list[str] = [];
    for item_id in paid_leaving {
        titles.append(paid_leaving[item_id]["title"]);
    }
    return "Refunds are not subtracted until they are received. This applies to: " + ", ".join(titles) + ".";
}

def _add_unknown(titles: list[str], title: str) -> None {
    if title not in titles {
        titles.append(title);
    }
}

"""Explain how the trip total moves from `before_items` to `after_items`.

Items are matched by id. An item with a new title or cost is a replacement:
its old cost leaves (or stays, if paid) and its new cost joins. An item only
in `before_items` was removed; one only in `after_items` was added.

`after_items` is the proposed plan itself. Do not include the "Prior payment"
expense Replan adds after acceptance; paid items are kept by this function.

`refund_estimates` maps a paid, replaced or removed item's id to a refund
that may be available, or None if unknown. `fees` are extra charges, each a
dict with "title", "cost_cents" (or None) and an optional "item_id".
"""
def explain_cost_change(trip: dict[str, any], before_items: list[dict[str, any]],
    after_items: list[dict[str, any]], refund_estimates: dict[str, any] | None = None,
    fees: list[dict[str, any]] | None = None) -> CostBreakdown {
    _check_trip(trip);
    before = _items_by_id(before_items, trip, "original");
    after = _items_by_id(after_items, trip, "proposed");
    estimates: dict[str, any] = {};
    if refund_estimates is not None {
        estimates = refund_estimates;
    }

    lines: list[CostChangeLine] = [];
    paid_leaving: dict[str, dict[str, any]] = {};
    booked_leaving: list[str] = [];
    unknown_titles: list[str] = [];

    original_total: int | None = 0;
    for item_id in before {
        item = before[item_id];
        cost = item.get("cost_cents");
        if cost is None {
            original_total = None;
            _add_unknown(unknown_titles, item["title"]);
        } elif original_total is not None {
            original_total += cost;
        }
        replacement = after.get(item_id);
        if replacement is not None and not _is_replaced(item, replacement) {
            continue;
        }
        if item.get("paid") {
            paid_leaving[item_id] = item;
        }
        if _is_booked_unpaid(item) {
            booked_leaving.append(item["title"]);
        }
        lines.extend(_leaving_lines(item, estimates));
        if replacement is not None {
            lines.append(_added_line(replacement));
        }
    }
    for item_id in after {
        if item_id not in before {
            lines.append(_added_line(after[item_id]));
        }
    }
    _check_refund_estimates(estimates, paid_leaving);

    fee_list: list[dict[str, any]] = [];
    if fees is not None {
        fee_list = fees;
    }
    for (index, fee) in enumerate(fee_list) {
        lines.append(_fee_line(fee, index));
    }

    # What the proposed plan counts: every proposed item, every kept payment and every fee.
    counted: list[tuple[str, int | None]] = [];
    for item_id in after {
        counted.append((after[item_id]["title"], after[item_id].get("cost_cents")));
    }
    for item_id in paid_leaving {
        counted.append((paid_leaving[item_id]["title"], paid_leaving[item_id].get("cost_cents")));
    }
    for line in lines {
        if line.kind == "fee" {
            counted.append((line.title, line.amount_cents));
        }
    }
    known = 0;
    all_known = True;
    # A booking left before it is paid may still cost a cancellation fee.
    for title in booked_leaving {
        all_known = False;
        _add_unknown(unknown_titles, title);
    }
    for (title, cents) in counted {
        if cents is None {
            all_known = False;
            _add_unknown(unknown_titles, title);
        } else {
            known += cents;
        }
    }

    projected: int | None = None;
    if all_known {
        projected = known;
    }
    difference: int | None = None;
    if projected is not None and original_total is not None {
        difference = projected - original_total;
    }
    return CostBreakdown(contract_version=COST_CHANGE_CONTRACT_VERSION, currency=trip["currency"],
        original_total_cents=original_total, projected_total_cents=projected,
        projected_known_cents=known, difference_cents=difference, lines=lines,
        unknown_costs=unknown_titles, refund_note=_refund_note(paid_leaving));
}
