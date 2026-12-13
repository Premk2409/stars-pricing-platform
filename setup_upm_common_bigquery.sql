-- ==============================================================================
-- Upstream BigQuery Pilot Setup for Project: upm-common-proj
-- Dataset: upm_pricing_ds
-- Table: sku_pricing_daily_snapshot
-- ==============================================================================

-- 1. Create Partitioned Snapshot Table
CREATE OR REPLACE TABLE `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` (
    gbq_partition_date DATE NOT NULL,
    loc_nbr INT64 NOT NULL,
    sku_upc_nbr STRING NOT NULL,
    price_type STRING NOT NULL,
    event_id STRING,
    event_name STRING,
    first_ticket_price NUMERIC NOT NULL,
    best_price NUMERIC NOT NULL,
    prior_price NUMERIC,
    display_code STRING,
    start_ts TIMESTAMP NOT NULL,
    end_ts TIMESTAMP,
    first_markdown_date DATE,
    sale_value NUMERIC,
    intermediate_price NUMERIC,
    intermediate_sale_value NUMERIC
)
PARTITION BY gbq_partition_date
CLUSTER BY loc_nbr, sku_upc_nbr
OPTIONS (
    description = "Daily 30-day forward price snapshot feed for PIM pricing ingestion pilot"
);

-- 2. Insert Pilot Representative Seed Data (Product 560825 / Levi's 501 Jeans)

-- A. UPC 070625891234 (Black, Size M) - MCOM (loc_nbr 875)
-- Past / Yesterday: Everyday Ticket $120.00
INSERT INTO `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` VALUES
(CURRENT_DATE(), 875, '070625891234', 'REGULAR', NULL, 'Everyday Regular Ticket', 120.00, 120.00, NULL, NULL, 
 TIMESTAMP('2026-11-01 00:00:00 UTC'), TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 SECOND), NULL, 0.00, NULL, NULL);

-- Present / Today: Winter Warm Up Promo $89.99 (Effective today for next 3 days)
INSERT INTO `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` VALUES
(CURRENT_DATE(), 875, '070625891234', 'PROMO', 'PCN-789012', 'Winter Warm Up Weekend', 120.00, 89.99, 120.00, 'WILL BE', 
 CURRENT_TIMESTAMP(), TIMESTAMP_ADD(CURRENT_TIMESTAMP(), INTERVAL 3 DAY), NULL, 25.00, 99.99, 16.67);

-- Future: One Day Sale Special $79.99 (Effective in 5 days for 24 hours)
INSERT INTO `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` VALUES
(CURRENT_DATE(), 875, '070625891234', 'PROMO', 'PCN-790114', 'One Day Sale Special', 120.00, 79.99, 120.00, NULL, 
 TIMESTAMP_ADD(CURRENT_TIMESTAMP(), INTERVAL 5 DAY), TIMESTAMP_ADD(CURRENT_TIMESTAMP(), INTERVAL 6 DAY), NULL, 33.33, NULL, NULL);

-- B. UPC 070625891235 (Black, Size L) - MCOM (loc_nbr 875)
INSERT INTO `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` VALUES
(CURRENT_DATE(), 875, '070625891235', 'PROMO', 'PCN-789012', 'Winter Warm Up Weekend', 120.00, 89.99, 120.00, 'WILL BE', 
 CURRENT_TIMESTAMP(), TIMESTAMP_ADD(CURRENT_TIMESTAMP(), INTERVAL 3 DAY), NULL, 25.00, 99.99, 16.67);

-- C. UPC 070625891236 (Red, Size M - Colorway Clearance) - MCOM (loc_nbr 875)
-- Clearance Markdown $59.99 (Permanent markdown)
INSERT INTO `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` VALUES
(CURRENT_DATE(), 875, '070625891236', 'CLEARANCE', 'PCN-788100', 'Clearance Final Markdown', 120.00, 59.99, 120.00, NULL, 
 TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 2 DAY), NULL, CURRENT_DATE(), 50.00, NULL, NULL);

-- D. UPC 070625891237 (Red, Size L - Colorway Clearance) - MCOM (loc_nbr 875)
INSERT INTO `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` VALUES
(CURRENT_DATE(), 875, '070625891237', 'CLEARANCE', 'PCN-788100', 'Clearance Final Markdown', 120.00, 59.99, 120.00, NULL, 
 TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 2 DAY), NULL, CURRENT_DATE(), 50.00, NULL, NULL);

-- E. UPC 070625891234 (Black, Size M) - Bloomingdale's BCOM (loc_nbr 959)
INSERT INTO `upm-common-proj.upm_pricing_ds.sku_pricing_daily_snapshot` VALUES
(CURRENT_DATE(), 959, '070625891234', 'PROMO', 'PCN-BCOM-4412', 'BCOM Friends & Family', 135.00, 99.99, 135.00, NULL, 
 CURRENT_TIMESTAMP(), TIMESTAMP_ADD(CURRENT_TIMESTAMP(), INTERVAL 3 DAY), NULL, 25.93, NULL, NULL);
