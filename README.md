# Superstore Profit Leakage Analysis

**SQL and Excel analysis of where a retailer loses money, and what to change to grow profit, not just sales.**

![Excel dashboard](images/dashboard.png)

## Overview

This project analyses four years (January 2014 to December 2017) of US retail order data from the public *Sample - Superstore* dataset. I audited and cleaned 9,994 order lines in SQL, traced losses by discount, product, state and customer, and rebuilt the key results in a formula-driven Excel workbook that reconciles back to the SQL.

## Business problem

Superstore generates healthy revenue, but a large share of its transactions lose money. Where is profit leaking, and what should leadership change?

## Objectives

1. Establish whether the data can be trusted, and document every fix.
2. Measure overall performance and how it has trended.
3. Locate the sources of loss.
4. Identify valuable, at-risk and unprofitable customers.
5. Turn the findings into recommendations.

## Key business questions

- How much profit does the business make, and how many orders lose money?
- Which categories, sub-categories, regions and states are unprofitable?
- How does discounting relate to profit?
- How do sales change by year and season?
- Which customers matter most, and which spend a lot but lose money?

## Headline numbers

| Revenue | Profit | Margin | Orders | Orders at a loss | Customers |
|---|---|---|---|---|---|
| $2,296,919 | $286,409 | 12.5% | 5,009 | 20.4% | 793 |

## Key findings

**1. Heavy discounting accounts for most losses.** Lines discounted 30% or more make up 88.7% of all losses ($138,503 of $156,119).

| Discount band | Sales | Profit | Margin |
|---|---|---|---|
| None | $1,087,908 | $320,988 | 29.5% |
| Up to 20% | $846,522 | $100,785 | 11.9% |
| 21–40% | $233,857 | -$35,805 | -15.3% |
| Over 40% | $128,632 | -$99,559 | -77.4% |

**2. Three sub-categories lose money.** Tables (-$17,725), Bookcases (-$3,473) and Supplies (-$1,189).

**3. Losses are concentrated geographically.** 10 of 49 states (including DC) are loss-making. The worst are Texas (-$25,729), Ohio (-$16,959) and Pennsylvania (-$15,560). Central has the lowest regional margin at 7.9%.

**4. Sales grew, margin moved much less.** Annual sales rose from $483,966 to $733,215, while margin went from 10.2% to 12.7%. September to December deliver 52% of sales.

**5. Some valuable customers have gone quiet.** 167 "At Risk (Big Spenders)" customers average 216 days since their last order, against 32 days for Champions.

**6. High spend does not guarantee profit.** 26 customers in the top spend quartile have negative total profit.

## Recommendations

| Recommendation | Size of the problem |
|---|---|
| Require approval for discounts above 20%, and block those above 30% unless margin is protected | $138,503 lost on lines discounted 30% or more |
| Reprice or renegotiate supplier cost for Tables, Bookcases and Supplies | $22,387 combined loss |
| Review pricing, freight and discount practice in loss-making states, worst three first | $98,235 lost across 10 states |
| Run a win-back campaign for At Risk big spenders and protect Champions with loyalty offers | $788,113 of sales in the At Risk segment |
| Review high-spend, loss-making accounts and cap their discounts or change terms | 26 customers |
| Plan stock and staffing ahead of the September to December peak | 52% of annual sales |

These figures show the size of each problem. They are not forecasts of recoverable profit.

## Approach

**Data audit (SQL).** Checked for NULLs, blank strings, stray spaces, inconsistent labels, duplicates, date logic, impossible values, ID conflicts and outliers.

**Cleaning.** The raw table is never modified; all fixes go into `clean_store`.

| Issue | Treatment |
|---|---|
| Dates stored as text | Converted to `DATE` |
| 1 exact duplicate line item | Removed with `ROW_NUMBER()` |
| 438 postal codes missing a leading zero | Padded to 5 digits |
| 16 product names with a trailing space | Trimmed |
| 32 product IDs with two names | One name per ID in `dim_product`, so joins do not inflate totals |
| Statistical outliers | Flagged and kept, because they are genuine large orders |

**Analysis.** Exploratory analysis, loss deep-dive (subqueries, CTEs), trends and rankings (window functions), RFM customer segmentation (views, joins, temporary table) and indexing.

**Validation (Excel).** A reconciliation sheet compares 72 SQL results with the matching Excel formulas. All 72 match.

## Excel workbook

[`excel/Superstore_Analysis.xlsx`](excel/Superstore_Analysis.xlsx) includes a dashboard, analysis sheets, a dropdown-driven Explorer, insights, reconciliation, data quality checks and a cleaning log. Download it to use it; GitHub cannot preview it.

<details>
<summary><b>More previews</b></summary>

**Category analysis**
![Category analysis](images/category_analysis.png)

**Discount analysis**
![Discount analysis](images/discount_analysis.png)

**Findings and recommendations**
![Insights](images/insights.png)

</details>

Previews were rendered from the workbook with LibreOffice, so styling may differ slightly in Excel.

## Tools

- **SQL** (MySQL 8.0+ syntax, tested on MariaDB 10.11): CTEs, window functions, views, temporary tables, indexes
- **Excel**: structured tables, named ranges, `SUMIFS`/`COUNTIFS`/`INDEX`-`MATCH`, conditional formatting, data validation, charts

## Limitations

- Single-retailer sample data ending in 2017.
- Cost, freight and returns are not available as separate fields.
- Associations, such as discount and loss, show where to investigate. They do not prove cause.

## Author

**Jeet Sarkar**
