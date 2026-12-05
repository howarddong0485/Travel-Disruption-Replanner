"""Person 1 draft contract for the budget ledger; not a shared schema.

All money is in whole cents of the trip's single currency. A trip with no
budget has budget_cents = None, never 0, so it is never reported as having
money left or as being over budget.
"""

glob LEDGER_CONTRACT_VERSION: str = "person1.budget-ledger.v1";

# A booking in one of these categories is committed once it is confirmed, even before it is paid.
glob COMMITTED_BOOKING_CATEGORIES: list[str] = ["transport", "stay"];

"""One item that has a cost, and how the ledger counted it."""
obj LedgerLine {
    has item_id: str;
    has title: str;
    has category: str;
    has cost_cents: int;
    has paid: bool;
    has committed: bool;     # paid, or a confirmed transport/stay booking
}

"""Budget totals for one trip. Each item's cost is counted exactly once."""
obj BudgetLedger {
    has contract_version: str;
    has trip_id: str;
    has currency: str;
    has budget_cents: int | None;      # None = no budget set
    has planned_cents: int;            # every item's cost
    has paid_cents: int;
    has unpaid_cents: int;             # planned minus paid ("Still to pay" in Roam)
    has committed_cents: int;
    has estimated_cents: int;          # planned minus committed
    has contingency_cents: int;        # money set aside for surprises
    has remaining_cents: int | None;   # budget minus planned minus contingency; None = no budget
    has over_budget_cents: int;        # 0 unless planned plus contingency exceeds the budget
    has lines: list[LedgerLine];       # items with a cost, in input order
}

glob COST_CHANGE_CONTRACT_VERSION: str = "person1.cost-change.v1";

# removed:   an unpaid item that leaves the plan; its planned cost leaves the total
#            (unknown for a booked transport or stay, which may have a cancellation fee)
# added:     a new or replacement item; its cost joins the total
# kept_paid: a paid item that leaves the plan; the payment stays in the total
# refund:    a possible refund for a kept_paid item; shown, never subtracted
# fee:       an extra charge, such as a change fee; it joins the total
glob COST_CHANGE_KINDS: list[str] = ["removed", "added", "kept_paid", "refund", "fee"];

"""One line of a cost breakdown.

amount_cents is the money the line is about. change_cents is what the line
does to the trip total: negative lowers it, 0 leaves it alone. None means
unknown, never zero.
"""
obj CostChangeLine {
    has kind: str;
    has item_id: str;
    has title: str;
    has amount_cents: int | None;
    has change_cents: int | None;
    has note: str;
}

"""How a trip's total moves from the original plan to a proposed one.

When every amount is known, original_total_cents plus every line's
change_cents equals projected_total_cents exactly. Refunds are listed but
never subtracted, because nothing has been received.
"""
obj CostBreakdown {
    has contract_version: str;
    has currency: str;
    has original_total_cents: int | None;    # None if any original cost is unknown
    has projected_total_cents: int | None;   # None if any counted cost is unknown
    has projected_known_cents: int;          # the known part; the total is at least this
    has difference_cents: int | None;        # projected minus original
    has lines: list[CostChangeLine];
    has unknown_costs: list[str];            # titles whose cost is unknown
    has refund_note: str;                    # "" unless a paid item is replaced or removed
}
