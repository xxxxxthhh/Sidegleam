# Portfolio analytics

In Personal, open Portfolio to review the positions and their supplied daily prices. Select a currency to see net market value, gross exposure, unrealized gain or loss, simulated NAV, and each holding's weight and contribution. The view is read-only. Edit quantities and costs in the position editor. The analytics run in memory from the supplied positions and quote histories. This view never fetches quotes, accesses credentials, or writes portfolio data.

## Valuation and coverage

- Monetary amounts use the indicated quote currency. The view does not convert or combine currencies. Signed shares represent long and short holdings. Zero-share watch entries are excluded.
- Net market value sums signed shares times the latest supplied daily close. Gross exposure sums the absolute position values. Gross weight divides a holding's absolute value by that currency's gross exposure. The latest exchange-local dates may differ across holdings. The displayed prices may be delayed or stale.
- Unrealized gain or loss is signed shares times close less per-share cost, using the same currency as the close. A missing or invalid close makes the currency's combined valuation and weights unavailable. Combined gain requires a valid gain for every assigned holding and a finite total. Individual results remain visible when they can be calculated.
- An invalid position, missing quote, or unsupported quote currency leaves that holding unassigned. Expand the notice to review these exclusions. Currency codes must be three uppercase letters so a unit such as GBp is never treated as GBP. Unassigned positions are excluded from all displayed currency segments. A blank result (—) means unavailable.

## Simulated NAV

For each currency, the chart multiplies **today's signed shares** by supplied daily closes and sums them on the exact exchange-local dates shared by all assigned holdings. It does not carry prices forward. It needs two or more shared dates and a positive initial net value. The first value is indexed to 100. A holding's contribution is its change in signed market value divided by the segment's starting net value, in percentage points. Contributions sum to the simulated return, subject to rounding.

The series is a price-based simulation of the current allocation. It uses supplied closes as-is, omits cash, historical trades, dividends, fees, FX and any separate corporate-action adjustments, and cannot show actual account returns. A date shared by exchanges can represent closes at different times. Gaps between shared dates carry no observations.
