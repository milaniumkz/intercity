export const DRIVER_ORDER_FEED_RADIUS_KM = 50;

// A conservative latitude prefilter. The exact radius is checked with
// the great-circle distance after loading candidates.
export const DRIVER_ORDER_FEED_LATITUDE_RANGE = DRIVER_ORDER_FEED_RADIUS_KM / 110;
