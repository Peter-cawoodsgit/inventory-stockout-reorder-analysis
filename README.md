# Inventory Stock-Out Risk & Reorder Analysis

SQL + Excel analysis identifying stock-out risk and reorder
priorities across a retail store network, using real daily sales
history to drive a statistical reorder-point model.

## Overview

A retailer needs to know, for every product at every store: are
we about to run out, and if so, how much should we reorder? This
project answers that with:

1. **SQL** (`sql/stockout_analysis.sql`) — computes each
   store/product's average daily demand and demand *variability*
   (standard deviation) directly from 731 days of real sales
   history, joins it against the latest inventory snapshot, and
   flags stock-out risk.
2. **Excel** (`excel/Inventory_Reorder_Model.xlsx`) — a live
   reorder-point model built on top of the SQL output: safety
   stock (statistical formula, not a guess), reorder point,
   Economic Order Quantity (EOQ), and a suggested order quantity
   for every at-risk item — plus a summary dashboard.

## Dataset

Retail Store Inventory dataset (Kaggle): 5 stores, 20 products,
daily observations from 2022-01-01 to 2024-01-01 (731 days per
store/product combination, no gaps — 73,100 rows total).

| Field | Used as |
|---|---|
| `Inventory Level` | Current stock on hand |
| `Units Sold` | Daily demand (used to compute mean and std. dev.) |
| `Price` | Used for revenue-at-risk and EOQ calculations |

**Data quality note:** `Category` is not a fixed attribute of
`Product ID` in this dataset — it varies row-by-row for the same
product. The SQL deliberately avoids grouping by `Category` for
demand statistics (which would fragment a single product's real
history into fake sub-series) and instead labels each product with
its single most-frequently-logged category for display purposes.
673 rows also have a negative `Demand Forecast`, which is excluded
from forecast-accuracy calculations.

## Key Design Decisions

- **Demand variability is real, not assumed.** With 731 daily
  observations per item, the standard deviation of daily sales is
  computed directly in SQL — enabling a textbook safety-stock
  formula (`z × σ × √lead time`) instead of an arbitrary buffer
  percentage.
- **Lead time is set to 1 day**, not a generic textbook value like
  7+ days. This dataset turns over inventory very fast (median
  ~1.9 days of stock on hand at current demand), so a longer lead
  time would push the reorder point above current stock for every
  single item — not informative. A 1-day lead time reflects a
  same-city/regional distribution model and is consistent with the
  data's own turnover pace.
- **Risk thresholds are percentile-based**, not fixed. Critical
  and At Risk cutoffs are set at this dataset's own 25th/75th
  percentiles of days-of-stock-remaining, since "fast-moving
  retail" and "slow-moving distributor" datasets have completely
  different natural time scales.

## Results

- **62 of 100** store/product combinations are below their
  reorder point at a 95% service level (z = 1.65)
- **$2.30M** total suggested order value across flagged items
- Highest reorder rates: **Furniture** and **Groceries**
  categories; **Store S001** and **S004**

## Repository Structure

```
.
├── sql/
│   └── stockout_analysis.sql          # Demand stats, risk flags, rollups
├── excel/
│   └── Inventory_Reorder_Model.xlsx   # Dashboard, Assumptions, Reorder Model
├── data/
│   ├── retail_store_inventory.csv     # Source data
│   └── stockout_risk_export.csv       # SQL output, feeds the Excel model
└── README.md
```

## Running the Project

```bash
# Load data and run the SQL analysis
sqlite3 inventory.db < sql/stockout_analysis.sql
```

Open `excel/Inventory_Reorder_Model.xlsx` — all formulas are live;
change any blue cell on the **Assumptions** sheet (lead time,
service level, cost inputs) and the Reorder Model and Dashboard
recalculate automatically.

## Author

Peter Tadiwanashe Kawudzu — BSc Honours Applied Statistics,
University of Zimbabwe.
