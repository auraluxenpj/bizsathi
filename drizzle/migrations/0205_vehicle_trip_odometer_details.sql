-- 0205: store structured trip details while keeping the existing odometer roll-up.
BEGIN;

ALTER TABLE public.vehicle_activity_logs
  ADD COLUMN trip_start_odometer numeric(12,1) CHECK (trip_start_odometer >= 0),
  ADD COLUMN trip_end_odometer numeric(12,1) CHECK (trip_end_odometer >= 0),
  ADD COLUMN trip_origin text,
  ADD COLUMN trip_destination text,
  ADD COLUMN trip_purpose text;

ALTER TABLE public.vehicle_activity_logs
  ADD COLUMN trip_distance_km numeric(12,1)
    GENERATED ALWAYS AS (
      CASE
        WHEN trip_start_odometer IS NOT NULL AND trip_end_odometer IS NOT NULL
        THEN trip_end_odometer - trip_start_odometer
        ELSE NULL
      END
    ) STORED;

ALTER TABLE public.vehicle_activity_logs
  ADD CONSTRAINT vehicle_activity_trip_details_check CHECK (
    (
      activity_type='trip'
      AND (
        (trip_start_odometer IS NULL AND trip_end_odometer IS NULL
          AND trip_origin IS NULL AND trip_destination IS NULL AND trip_purpose IS NULL)
        OR
        (trip_start_odometer IS NOT NULL AND trip_end_odometer IS NOT NULL
          AND trip_end_odometer >= trip_start_odometer
          AND length(btrim(coalesce(trip_origin,''))) BETWEEN 1 AND 160
          AND length(btrim(coalesce(trip_destination,''))) BETWEEN 1 AND 160
          AND length(btrim(coalesce(trip_purpose,''))) BETWEEN 1 AND 1000
          AND odometer IS NOT DISTINCT FROM trip_end_odometer)
      )
    )
    OR
    (
      activity_type<>'trip'
      AND trip_start_odometer IS NULL AND trip_end_odometer IS NULL
      AND trip_origin IS NULL AND trip_destination IS NULL AND trip_purpose IS NULL
    )
  );

COMMENT ON COLUMN public.vehicle_activity_logs.trip_distance_km IS
  'Generated distance from the recorded trip start and end odometer readings; legacy trip rows remain NULL.';

COMMIT;
