-- BizSathi is configured for Nepal: rental workspace monetary values are NPR.
-- This changes currency metadata only; it does not convert or modify any monetary amounts.
ALTER TABLE public.rental_workspaces
  ALTER COLUMN currency SET DEFAULT 'NPR';

UPDATE public.rental_workspaces
SET currency = 'NPR'
WHERE currency IS DISTINCT FROM 'NPR';
