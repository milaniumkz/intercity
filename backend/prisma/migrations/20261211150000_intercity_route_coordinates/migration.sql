ALTER TABLE "DriverIntercityRoute"
  ADD COLUMN "fromLat" DOUBLE PRECISION,
  ADD COLUMN "fromLng" DOUBLE PRECISION,
  ADD COLUMN "toLat" DOUBLE PRECISION,
  ADD COLUMN "toLng" DOUBLE PRECISION;

WITH city_points AS (
  SELECT lower(trim(name)) AS name, min(lat) AS lat, min(lng) AS lng
  FROM "City"
  WHERE "isActive"
  GROUP BY lower(trim(name))
  HAVING count(*) = 1
), route_points AS (
  SELECT route.id, pickup.lat AS "fromLat", pickup.lng AS "fromLng",
         destination.lat AS "toLat", destination.lng AS "toLng"
  FROM "DriverIntercityRoute" AS route
  LEFT JOIN city_points AS pickup
    ON pickup.name = lower(trim(split_part(route."fromCity", ',', 1)))
  LEFT JOIN city_points AS destination
    ON destination.name = lower(trim(split_part(route."toCity", ',', 1)))
)
UPDATE "DriverIntercityRoute" AS route
SET "fromLat" = points."fromLat", "fromLng" = points."fromLng",
    "toLat" = points."toLat", "toLng" = points."toLng"
FROM route_points AS points
WHERE route.id = points.id
  AND (points."fromLat" IS NOT NULL OR points."toLat" IS NOT NULL);
