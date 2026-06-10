ALTER TABLE public.routes ALTER COLUMN base_address_snapshot DROP NOT NULL;
ALTER TABLE public.routes ALTER COLUMN base_lat_snapshot DROP NOT NULL;
ALTER TABLE public.routes ALTER COLUMN base_lng_snapshot DROP NOT NULL;