"""Synthetic Roam trips and items for ledger tests. No real bookings.

Shapes match Roam's TripView and ItemView. Each function returns new dicts.
"""

def _item(id: str, title: str, category: str, cost_cents: int, done: bool, paid: bool) -> dict[str, any] {
    return {"id": id, "trip_id": "ledger-trip", "title": title, "category": category,
        "date": "", "time": "", "location": "", "reference": "", "notes": "",
        "cost_cents": cost_cents, "done": done, "paid": paid};
}

"""A Boston trip with a USD 2,000.00 budget."""
def ledger_trip -> dict[str, any] {
    return {"id": "ledger-trip", "title": "Demo Boston trip", "destination": "Boston",
        "start_date": "2026-11-01", "end_date": "2026-11-05", "currency": "USD",
        "budget_cents": 200000, "notes": ""};
}

"""Six items: planned 1,560.00, paid 575.00, committed 1,475.00."""
def ledger_items -> list[dict[str, any]] {
    return [
        _item("hotel", "Demo hotel", "stay", 90000, True, False),            # confirmed, not paid: committed
        _item("flight", "Demo flight", "transport", 45000, True, True),      # paid: committed
        _item("museum", "Demo museum", "activity", 6000, False, True),       # paid: committed
        _item("dinner", "Demo dinner", "food", 8500, False, False),          # estimated
        _item("insurance", "Demo insurance", "expense", 6500, False, True),  # paid: committed
        _item("passport", "Passport", "packing", 0, False, False)            # no cost: not a ledger line
    ];
}

"""The same trip with a USD 1,500.00 budget, so the items overspend by 60.00."""
def over_budget_trip -> dict[str, any] {
    trip = ledger_trip();
    trip["budget_cents"] = 150000;
    return trip;
}

"""The same trip with no budget set (0 in Roam)."""
def no_budget_trip -> dict[str, any] {
    trip = ledger_trip();
    trip["budget_cents"] = 0;
    return trip;
}

"""The synthetic Boston trip from Replan's demo (replan/engine.jac seed_demo), as a pure copy."""
def replan_demo_trip -> dict[str, any] {
    return {"id": "replan-demo", "title": "Backup & replan demo", "destination": "Boston",
        "start_date": "2026-11-01", "end_date": "2026-11-03", "currency": "USD",
        "budget_cents": 150000, "notes": ""};
}

def _demo_item(id: str, title: str, category: str, date: str, time: str, cost_cents: int,
    duration_minutes: int, latest_start: str, fixed: bool) -> dict[str, any] {
    return {"id": id, "trip_id": "replan-demo", "title": title, "category": category,
        "date": date, "time": time, "location": "Mock Boston", "reference": "",
        "notes": "Synthetic demo item", "cost_cents": cost_cents, "done": 0, "paid": 0,
        "duration_minutes": duration_minutes, "latest_start": latest_start, "fixed": int(fixed),
        "protected": fixed, "journey": None};
}

"""Replan demo items: USD 705.00 planned, nothing paid. Same values as seed_demo."""
def replan_demo_items -> list[dict[str, any]] {
    return [
        _demo_item("flight", "Flight arrival", "transport", "2026-11-01", "15:00", 30000, 30, "", False),
        _demo_item("car", "Rental-car pickup", "transport", "2026-11-01", "16:00", 9000, 30, "2026-11-01T17:00", False),
        _demo_item("hotel", "Hotel check-in", "stay", "2026-11-01", "17:00", 24000, 30, "2026-11-01T22:00", False),
        _demo_item("dinner", "Dinner reservation", "food", "2026-11-01", "19:00", 4500, 60, "2026-11-01T19:30", False),
        _demo_item("museum", "Museum visit — keep this", "activity", "2026-11-02", "10:00", 2000, 90, "2026-11-02T10:00", True),
        _demo_item("walk", "Outdoor harbor walk", "activity", "2026-11-02", "14:00", 1000, 60, "", False)
    ];
}

"""Replan demo links: flight → car → hotel → dinner, and hotel → museum (seed_demo's order)."""
def replan_demo_dependencies -> list[dict[str, any]] {
    links: list[dict[str, any]] = [];
    for (first, second) in [("flight", "car"), ("car", "hotel"), ("hotel", "dinner"), ("hotel", "museum")] {
        links.append({"trip_id": "replan-demo", "prerequisite_id": first, "dependent_id": second,
            "buffer_minutes": 30});
    }
    return links;
}
