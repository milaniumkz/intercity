"""Accept only the four fields produced by the read-only status collector."""
import datetime
import sys

COMPONENTS = {
    "backend", "postgres", "caddy", "identity", "routing", "disk_free_kib",
    "trips", "trip_status", "notifications", "referrals", "telemetry",
}


def main():
    rows = []
    try:
        for line in sys.stdin:
            at, code, component, count = line.rstrip("\n").split("\t")
            if len(at) != 20:
                raise ValueError
            datetime.datetime.strptime(at, "%Y-%m-%dT%H:%M:%SZ")
            if component not in COMPONENTS or code not in {"102", "200", *map(str, range(400, 600))}:
                raise ValueError
            if not count.isascii() or not count.isdecimal() or len(count) > 16:
                raise ValueError
            rows.append((at, code, component, count))
            if len(rows) > 20000:
                raise ValueError
    except ValueError:
        print("Collector output validation failed", file=sys.stderr)
        return 1
    if not rows:
        print("Collector returned no rows", file=sys.stderr)
        return 1
    for row in rows:
        print("\t".join(row))
    return 0


if __name__ == "__main__":
    sys.exit(main())
