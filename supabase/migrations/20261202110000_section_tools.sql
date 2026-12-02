-- Which tools a category shows: barcode scan, share the list, compare prices.
-- null keeps the old behaviour (shopping categories get them, others do not);
-- a list is what the household chose when creating or editing the category.
alter table public.sections add column if not exists tools text[]
  check (tools is null or tools <@ array['scan', 'share', 'prices']::text[]);
