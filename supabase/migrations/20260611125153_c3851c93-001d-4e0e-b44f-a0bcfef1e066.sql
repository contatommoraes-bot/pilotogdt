ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS audit_query TEXT;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.addresses TO authenticated;
GRANT ALL ON public.addresses TO service_role;
