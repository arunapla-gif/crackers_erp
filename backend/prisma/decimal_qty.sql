-- Run once on the database BEFORE releasing decimal Kg. Existing whole numbers are kept.
BEGIN;
ALTER TABLE crackers."Purchase" ALTER COLUMN qty TYPE double precision;
ALTER TABLE crackers."PurchaseItem" ALTER COLUMN qty TYPE double precision;
ALTER TABLE crackers."StockLedger" ALTER COLUMN qty TYPE double precision;
ALTER TABLE crackers."StockTransfer" ALTER COLUMN qty TYPE double precision;
ALTER TABLE crackers."StockTransferItem" ALTER COLUMN qty TYPE double precision;
COMMIT;
