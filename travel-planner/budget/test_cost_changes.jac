"""Deterministic checks for the line-by-line cost breakdown (issue #80)."""
import copy;
import json;
import from budget.models { CostBreakdown, COST_CHANGE_CONTRACT_VERSION }
import from budget.fixtures { replan_demo_trip, replan_demo_items, replan_demo_dependencies }
import from budget.changes { explain_cost_change }
import from events.simulator { simulated_event }
import from replan.backups { backups_for }
import from replan.engine { affected_ids, candidates, build_combination }

def demo_state(items: list[dict[str, any]]) -> dict[str, any] {
    return {"trip": replan_demo_trip(), "journey": None, "connection_facts": {}, "items": items,
        "dependencies": replan_demo_dependencies(), "version": 1};
}

"""The demo items with some replaced by id, as a proposed plan."""
def with_changes(items: list[dict[str, any]], replacements: dict[str, dict[str, any]]) -> list[dict[str, any]] {
    result: list[dict[str, any]] = [];
    for item in items {
        if item["id"] in replacements {
            changed = copy.deepcopy(item);
            changed.update(replacements[item["id"]]);
            result.append(changed);
        } else {
            result.append(copy.deepcopy(item));
        }
    }
    return result;
}

"""Original total plus every line's effect; must equal the projected total."""
def sum_of_lines(breakdown: CostBreakdown) -> int {
    original = breakdown.original_total_cents;
    assert original is not None, "the original total must be known to add up the lines";
    total: int = original;
    for line in breakdown.lines {
        change = line.change_cents;
        assert change is not None, line.title + " has an unknown change";
        total += change;
    }
    return total;
}

def kinds(breakdown: CostBreakdown) -> list[str] {
    return [line.kind + ":" + line.item_id for line in breakdown.lines];
}

"""The ValueError message for bad input, or "" if it was accepted."""
def error_for(before: list[dict[str, any]], after: list[dict[str, any]], refunds: any = None, fees: any = None) -> str {
    try { explain_cost_change(replan_demo_trip(), before, after, refunds, fees); }
    except ValueError as error { return str(error); }
    return "";
}

def rejected(before: list[dict[str, any]], after: list[dict[str, any]], refunds: any = None, fees: any = None) -> bool {
    return error_for(before, after, refunds, fees) != "";
}

test "the three reviewed delay alternatives add up line by line" {
    # Issue #80: after a 180-minute flight delay the demo total of 705.00 fell to 597, 620 and 660.
    car_and_dinner = [
        ({"title": "Mock later transfer", "cost_cents": 1500}, {"title": "Mock takeaway", "cost_cents": 1200}, 59700),
        ({"title": "Mock later transfer", "cost_cents": 1500}, {"title": "Mock later dinner", "cost_cents": 3500}, 62000),
        ({"title": "Mock taxi", "cost_cents": 5500}, {"title": "Mock later dinner", "cost_cents": 3500}, 66000)
    ];
    for (car, dinner, expected) in car_and_dinner {
        before = replan_demo_items();
        after = with_changes(before, {"car": car, "dinner": dinner});
        breakdown = explain_cost_change(replan_demo_trip(), before, after);
        assert breakdown.contract_version == COST_CHANGE_CONTRACT_VERSION and breakdown.currency == "USD";
        assert breakdown.original_total_cents == 70500;
        assert breakdown.projected_total_cents == expected;
        assert breakdown.difference_cents == expected - 70500;
        assert sum_of_lines(breakdown) == expected;
        assert kinds(breakdown) == ["removed:car", "added:car", "removed:dinner", "added:dinner"];
        assert breakdown.lines[0].change_cents == -9000 and breakdown.lines[2].change_cents == -4500;
        # Nothing was paid, so there is no refund line and no refund note.
        assert breakdown.refund_note == "" and breakdown.unknown_costs == [];
    }
}

test "every alternative the real Replan engine finds for the demo delay adds up" {
    items = replan_demo_items();
    state = demo_state(items);
    event = simulated_event("replan-demo", "flight", "delayed", 180, "demo-delay");
    affected = affected_ids(state, "flight");
    backups: list[dict[str, any]] = [];
    for item in items {
        if item["id"] in affected {
            backups.extend(backups_for(item));
        }
    }
    (results, errors) = candidates({"state": state, "event": event, "affected": affected, "backups": backups});
    assert len(results) > 0, json.dumps(errors);
    totals: list[int] = [];
    for result in results {
        replacements: dict[str, dict[str, any]] = {};
        for change in result["changes"] {
            replacements[change["item_id"]] = change["after"];
        }
        breakdown = explain_cost_change(replan_demo_trip(), items, with_changes(items, replacements));
        assert breakdown.projected_total_cents == result["projected_total_cents"], result["candidate_id"];
        assert sum_of_lines(breakdown) == result["projected_total_cents"], result["candidate_id"];
        totals.append(result["projected_total_cents"]);
    }
    for reviewed in [59700, 62000, 66000] {
        assert reviewed in totals, str(totals);
    }
}

test "a replaced paid item stays counted and its refund is listed, not subtracted" {
    before = replan_demo_items();
    before[2]["paid"] = 1;    # hotel already paid
    after = with_changes(before, {"hotel": {"title": "Mock guesthouse", "cost_cents": 8000, "paid": 0}});
    breakdown = explain_cost_change(replan_demo_trip(), before, after);
    assert kinds(breakdown) == ["kept_paid:hotel", "refund:hotel", "added:hotel"];
    assert breakdown.lines[0].amount_cents == 24000 and breakdown.lines[0].change_cents == 0;
    assert breakdown.lines[1].amount_cents is None and breakdown.lines[1].change_cents == 0;
    # The guesthouse is a new purchase on top of the paid hotel: the total goes up.
    assert breakdown.projected_total_cents == 70500 + 8000;
    assert sum_of_lines(breakdown) == breakdown.projected_total_cents;
    assert breakdown.refund_note == "Refunds are not subtracted until they are received. This applies to: Hotel check-in.";
}

test "a paid item rebooked with an identical backup keeps its payment, as Replan does" {
    # The car was already swapped for the taxi backup and paid. Interrupting it offers the same taxi again.
    items = replan_demo_items();
    items[1].update({"title": "Mock taxi", "cost_cents": 5500, "paid": 1});
    state = demo_state(items);
    event = simulated_event("replan-demo", "car", "interrupted", 0, "taxi-again");
    result = build_combination(state, event, affected_ids(state, "car"), {"car": "car:taxi"});
    replacements: dict[str, dict[str, any]] = {};
    for change in result["changes"] {
        replacements[change["item_id"]] = change["after"];
    }
    breakdown = explain_cost_change(replan_demo_trip(), items, with_changes(items, replacements));
    assert result["retained_paid_cents"] == 5500;
    assert breakdown.projected_total_cents == result["projected_total_cents"];
    assert kinds(breakdown) == ["kept_paid:car", "refund:car", "added:car"];
    assert sum_of_lines(breakdown) == result["projected_total_cents"];
}

test "a same-title item with a new price is a replacement" {
    before = replan_demo_items();
    after = with_changes(before, {"dinner": {"cost_cents": 5000}});
    breakdown = explain_cost_change(replan_demo_trip(), before, after);
    assert kinds(breakdown) == ["removed:dinner", "added:dinner"];
    assert breakdown.lines[0].change_cents == -4500 and breakdown.lines[1].change_cents == 5000;
    assert breakdown.projected_total_cents == 71000 and sum_of_lines(breakdown) == 71000;
}

test "replacing a booked but unpaid stay leaves the total unknown" {
    before = replan_demo_items();
    before[2]["done"] = 1;    # hotel confirmed, not paid: cancelling may cost a fee
    after = with_changes(before, {"hotel": {"title": "Mock guesthouse", "cost_cents": 8000, "done": 0}});
    breakdown = explain_cost_change(replan_demo_trip(), before, after);
    assert kinds(breakdown) == ["removed:hotel", "added:hotel"];
    assert breakdown.lines[0].change_cents is None and "cancellation terms" in breakdown.lines[0].note;
    assert breakdown.projected_total_cents is None and breakdown.difference_cents is None;
    assert breakdown.unknown_costs == ["Hotel check-in"];
    # A confirmed dinner is not a booking that can carry a fee, so its cost still leaves.
    dinner_done = replan_demo_items();
    dinner_done[3]["done"] = 1;
    dropped = explain_cost_change(replan_demo_trip(), dinner_done,
        [item for item in copy.deepcopy(dinner_done) if item["id"] != "dinner"]);
    assert dropped.lines[0].change_cents == -4500 and dropped.projected_total_cents == 66000;
}

test "a removed item with an unknown planned cost is not counted as zero" {
    before = replan_demo_items();
    before[3]["cost_cents"] = None;
    after = [item for item in copy.deepcopy(before) if item["id"] != "dinner"];
    breakdown = explain_cost_change(replan_demo_trip(), before, after);
    assert breakdown.lines[0].kind == "removed" and breakdown.lines[0].change_cents is None;
    assert breakdown.original_total_cents is None and breakdown.difference_cents is None;
    # Nothing unknown is left in the plan, so its new total is known.
    assert breakdown.projected_total_cents == 66000;
    assert breakdown.unknown_costs == ["Dinner reservation"];
}

test "a known refund estimate is shown but still not subtracted" {
    before = replan_demo_items();
    before[2]["paid"] = 1;
    after = with_changes(before, {"hotel": {"title": "Mock guesthouse", "cost_cents": 8000, "paid": 0}});
    breakdown = explain_cost_change(replan_demo_trip(), before, after, {"hotel": 12000});
    assert breakdown.lines[1].kind == "refund" and breakdown.lines[1].amount_cents == 12000;
    assert breakdown.lines[1].change_cents == 0;
    assert breakdown.projected_total_cents == 78500;
}

test "removed items, added items and fees each get a line" {
    before = replan_demo_items();
    before[5]["paid"] = 1;    # harbor walk already paid
    after = [item for item in replan_demo_items() if item["id"] not in ["dinner", "walk"]];
    extra = copy.deepcopy(before[0]);
    extra.update({"id": "gallery", "title": "Mock indoor gallery", "category": "activity", "cost_cents": 1000});
    after.append(extra);
    breakdown = explain_cost_change(replan_demo_trip(), before, after,
        fees=[{"title": "Change fee", "cost_cents": 500, "item_id": "car"}]);
    assert kinds(breakdown) == ["removed:dinner", "kept_paid:walk", "refund:walk", "added:gallery", "fee:car"];
    assert breakdown.projected_total_cents == 70500 - 4500 + 1000 + 500;
    assert sum_of_lines(breakdown) == breakdown.projected_total_cents;
    assert "Outdoor harbor walk" in breakdown.refund_note and "Dinner" not in breakdown.refund_note;
}

test "an item that only moves to a new time gets no line" {
    before = replan_demo_items();
    after = with_changes(before, {"hotel": {"time": "21:00"}, "dinner": {"date": "2026-11-02"}});
    breakdown = explain_cost_change(replan_demo_trip(), before, after);
    assert breakdown.lines == [];
    assert breakdown.projected_total_cents == 70500 and breakdown.difference_cents == 0;
    assert breakdown.refund_note == "";
}

test "an unknown cost stays unknown and is never counted as zero" {
    before = replan_demo_items();
    after = with_changes(before, {"dinner": {"title": "Mock late-hours cafe", "cost_cents": None}});
    breakdown = explain_cost_change(replan_demo_trip(), before, after);
    assert breakdown.lines[1].kind == "added" and breakdown.lines[1].change_cents is None;
    assert breakdown.projected_total_cents is None and breakdown.difference_cents is None;
    # The known part: 705 minus the 45 dinner. The real total is at least this.
    assert breakdown.projected_known_cents == 66000;
    assert breakdown.unknown_costs == ["Mock late-hours cafe"];

    unknown_fee = explain_cost_change(replan_demo_trip(), before, before, fees=[{"title": "Change fee", "cost_cents": None}]);
    assert unknown_fee.projected_total_cents is None and unknown_fee.projected_known_cents == 70500;
    assert unknown_fee.unknown_costs == ["Change fee"];

    unknown_original = replan_demo_items();
    unknown_original[4]["cost_cents"] = None;
    same = explain_cost_change(replan_demo_trip(), unknown_original, copy.deepcopy(unknown_original));
    assert same.original_total_cents is None and same.projected_total_cents is None;
    assert same.lines == [] and same.unknown_costs == ["Museum visit — keep this"];
}

test "bad input is rejected with a clear error" {
    items = replan_demo_items();
    assert "listed more than once" in error_for(items + [copy.deepcopy(items[0])], items);
    other_trip = copy.deepcopy(items);
    other_trip[0]["trip_id"] = "someone-else";
    assert error_for(items, other_trip) == "Item flight belongs to a different trip";
    for bad_cost in [-1, 12.5, True] {
        bad = copy.deepcopy(items);
        bad[1]["cost_cents"] = bad_cost;
        assert rejected(items, bad), repr(bad_cost);
    }
    euro = copy.deepcopy(items);
    euro[1]["currency"] = "EUR";
    assert "exchange-rate record" in error_for(items, euro);
    blank_id = copy.deepcopy(items);
    blank_id[0]["id"] = " ";
    assert rejected(blank_id, items);
    # A refund estimate must belong to a paid item that is leaving, and cannot exceed what was paid.
    assert "not a paid item being replaced or removed" in error_for(items, items, {"car": 100});
    paid = copy.deepcopy(items);
    paid[1]["paid"] = 1;
    after = with_changes(paid, {"car": {"title": "Mock taxi", "cost_cents": 5500, "paid": 0}});
    assert error_for(paid, after, {"car": 9001}) == "The refund estimate for car is more than was paid";
    assert rejected(paid, after, {"car": -5});
    assert not rejected(paid, after, {"car": 9000});
    assert rejected(items, items, None, [{"title": " ", "cost_cents": 100}]);
    assert error_for(items, items, None, [{"title": None, "cost_cents": 100}]) == "Each fee needs a title";
    assert rejected(items, items, None, [{"title": "Fee", "cost_cents": -100}]);

    no_currency = replan_demo_trip();
    no_currency["currency"] = "";
    raised = False;
    try { explain_cost_change(no_currency, items, items); }
    except ValueError { raised = True; }
    assert raised;
}

test "the trip, items, refunds and fees are not changed" {
    trip = replan_demo_trip();
    before = replan_demo_items();
    before[2]["paid"] = 1;
    after = with_changes(before, {"hotel": {"title": "Mock guesthouse", "cost_cents": 8000, "paid": 0}});
    refunds = {"hotel": 5000};
    fees = [{"title": "Change fee", "cost_cents": 500}];
    snapshot = json.dumps([trip, before, after, refunds, fees], sort_keys=True);
    explain_cost_change(trip, before, after, refunds, fees);
    assert json.dumps([trip, before, after, refunds, fees], sort_keys=True) == snapshot;
}
