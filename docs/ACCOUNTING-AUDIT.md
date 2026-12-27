# Accounting follow-up: supplier purchase returns

## Implemented
- Partial and repeated returns can reference received purchase-order lines only.
- Returned quantity is capped at received quantity less previously posted returns.
- The RPC locks the purchase order and affected warehouse/product pairs before checking on-hand stock.
- A return cannot remove more units than are currently available and unreserved in the purchase warehouse.
- Supplier returns take the same warehouse/product advisory lock as customer order reservations, and subtract active reservations before validating available stock.
- Inventory movements are immutable negative return movements.
- The credit note uses the original purchase-line unit cost, reduces inventory (debit supplier payable / credit inventory), and creates a supplier-ledger payment movement with a negative delta so the supplier balance is reduced.
- The operation is atomic and supports a client request key to prevent duplicate posting after retries.
- Direct table access is revoked; tenant- and role-checked RPCs provide the UI data and posting action.
- Credit purchase journal lines now carry the supplier party dimension; the internal posting helper is not directly executable by authenticated clients.

## Accounting boundary
A purchase return creates a supplier credit note; it does not claim that cash has been refunded. If the supplier later pays cash/bank, that settlement must be recorded separately using the supplier payment workflow. Purchase line schema currently has no separate tax/freight components, so the credit note reverses the recorded inventory cost only.

## Remaining audit items
- Cash/bank settlement of supplier credit notes and supplier advances.
- Refund/cancel paid store orders before delivery.
- External marketplace escrow and settlement adapter.
- Full end-to-end purchase/return tests require a non-production tenant with real seeded test data; no synthetic production transactions were created.

## Directory API compatibility
- The old 8-argument `pub_search2` overload was removed after verifying it had no database dependents. The remaining 9-argument RPC retains a default `p_sort`, so older clients that omit the sort argument continue to resolve unambiguously.
