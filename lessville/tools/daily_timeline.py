#!/usr/bin/env python3
"""BL-0148 step 2b: one Lessville day (06:30-22:00 sim clock; agentd skips the
night) as a list of service-state snapshots, for tools/sim_daily.gd.

Transcribed from backend/agentd/src/sim.rs (no live service, no LessDB):
  * named agents: the deterministic routine arms (ama/sam/lin/maya/bo, sim.rs
    ~4088-4450), on_arrive plans (~3742-3930), on_bus_alight (~3934) and go()/
    travel() (~2450-2490: 8 min walk, 12 min "exit" when either end is off-map;
    off-map = away, grocery, school, gym, trail), on the DEFAULT branch of every
    memory-dependent decision (no muddy-trail memory, no open errand, no restock
    request) and the scripted Day-1 bus delay (08:00 bus +15 min, sim.rs:788).
    Buses run every 20 min 07:00-21:00; riders board/alight at the scheduled
    minute + delay.
  * background: exact port of background_characters() + tick_background()
    (sim.rs ~588-680, ~2880-2915) with seeded_roll() in u64 arithmetic,
    generation 1 world seed.
Output: JSON list of {"minute", "agents", "background"} at every minute where
anything changes.
"""
import json, sys

M = (1 << 64) - 1
DAY, DAY_START, DAY_END = 1440, 390, 1320
OFFMAP = {"away", "grocery", "school", "gym", "trail"}
PLACE = {"cafe": "Less Café", "home": "Home", "office": "Office", "park": "Park", "bus_stop": "Bus stop",
         "grocery": "FreshMart", "trail": "Trail", "away": "Out of town", "school": "University", "gym": "Gym"}


def seeded_roll(seed, day, bucket):
    x = (seed ^ ((day * 0x9E3779B97F4A7C15) & M) ^ ((bucket * 0xBF58476D1CE4E5B9) & M)) & M
    x ^= x >> 30
    x = (x * 0xBF58476D1CE4E5B9) & M
    x ^= x >> 27
    return (x * 0x94D049BB133111EB) & M


def day_of(m):
    return m // DAY + 1


def build(day=1, generation=1):
    world_seed = 0x4C45535356494C4C ^ generation
    base = (day - 1) * DAY
    bg_rows = [("citizen-01", "home", "cafe"), ("citizen-02", "grocery", "bus_stop"), ("citizen-03", "home", "park"),
               ("citizen-04", "office", "grocery"), ("citizen-05", "cafe", "office"), ("citizen-06", "school", "cafe"),
               ("citizen-07", "grocery", "home"), ("citizen-08", "park", "home")]
    bg = [{"id": i, "location": l, "target": t, "next_change": DAY_START + 10 + k * 7,
           "seed": (world_seed + (k + 1) * 7919) & M} for k, (i, l, t) in enumerate(bg_rows)]
    routes = [["home", "cafe", "office", "home"], ["grocery", "bus_stop", "office", "grocery"],
              ["home", "park", "cafe", "home"], ["office", "grocery", "home", "office"]]
    ag = {i: {"id": i, "name": i.capitalize(), "location": l, "travel": None, "activity": a}
          for i, l, a in [("maya", "cafe", "Opening the café"), ("sam", "home", "Getting ready for work"),
                          ("lin", "away", "At the dorm"), ("ama", "home", "Making breakfast"), ("bo", "away", "Off shift")]}
    plans = []  # (at, agent, action)
    flags = {"lin_await_bus": False, "lin_bus_to": "away"}
    delays = {base + 480: 15} if day == 1 else {}

    def travel(i, to, mins, mode, now):
        a = ag[i]
        if a["location"] == to:
            return
        a["travel"] = {"from": a["location"], "to": to, "depart": now, "arrive": now + mins, "mode": mode}
        a["location"] = "transit"
        a["activity"] = "Heading to " + PLACE.get(to, to)

    def go(i, to, now):
        frm = at(i)
        if frm in OFFMAP or to in OFFMAP:
            travel(i, to, 12, "exit", now)
        else:
            travel(i, to, 8, "walk", now)

    def at(i):
        return ag[i]["location"]

    def on_arrive(i, loc, now):
        if (i, loc) == ("sam", "grocery"):
            plans.append((now + 12, "sam", "go:home"))
        elif (i, loc) == ("ama", "grocery"):
            plans.append((now + 20, "ama", "go:home"))
        elif (i, loc) == ("ama", "trail"):
            plans.append((now + 45, "ama", "go:home"))
        elif (i, loc) == ("bo", "trail"):
            plans.append((now + 8, "bo", "go:away"))
        ag[i]["activity"] = "At " + PLACE.get(loc, loc)

    snaps = []
    last = None
    for now in range(base + DAY_START, base + DAY_END):
        md = now - base
        # arrivals
        for i, a in ag.items():
            t = a["travel"]
            if t and now >= t["arrive"] and t["mode"] != "bus":
                a["location"] = t["to"]; a["travel"] = None
                on_arrive(i, t["to"], now)
        # buses: every 20 min 07:00-21:00 (sim.rs:405 window 420..=1260)
        for sched in range(base + 420, base + 1261, 20):
            if now == sched + delays.get(sched, 0):
                for p in [p for p in plans if p[0] == sched and p[2].startswith("ride")]:
                    plans.remove(p)
                    a = ag[p[1]]; a["location"] = "bus_stop"; a["travel"] = None; a["activity"] = "Stepping off the bus"
                    if p[1] == "lin":
                        go("lin", "cafe", now)
                if flags["lin_await_bus"] and at("lin") == "bus_stop":
                    flags["lin_await_bus"] = False
                    travel("lin", flags["lin_bus_to"], 15, "bus", now)
        # bus riders arrive off-map after 15 min
        for i, a in ag.items():
            t = a["travel"]
            if t and t["mode"] == "bus" and now >= t["arrive"]:
                a["location"] = t["to"]; a["travel"] = None; on_arrive(i, t["to"], now)
        # plans
        for p in [p for p in plans if p[0] <= now and not p[2].startswith("ride")]:
            plans.remove(p)
            if p[2].startswith("go:"):
                go(p[1], p[2][3:], now)
        # routines (default branches)
        if md == 420 and at("ama") == "home": go("ama", "park", now)
        if md == 460 and at("ama") == "park": go("ama", "home", now)
        if md == 570 and at("ama") == "home": go("ama", "grocery", now)
        if md == 990 and at("ama") == "home": go("ama", "trail", now)
        if md == 465 and at("sam") == "home": go("sam", "cafe", now)
        if md == 490 and at("sam") == "cafe": go("sam", "office", now)
        if md == 750 and at("sam") == "office": go("sam", "cafe", now)
        if md == 795 and at("sam") == "cafe": go("sam", "office", now)
        if md == 1080 and at("sam") == "office": go("sam", "home", now)
        if md == 420 and at("lin") == "away":
            plans.append((base + 480, "lin", "ride:in")); ag["lin"]["activity"] = "Walking to the dorm bus stop"
        if md == 600 and at("lin") == "cafe":
            flags["lin_bus_to"] = "school"; travel("lin", "bus_stop", 6, "walk", now); flags["lin_await_bus"] = True
        if md == 900 and at("lin") == "school":
            plans.append((base + 920, "lin", "ride:back")); ag["lin"]["activity"] = "Riding the bus back"
        if md == 1050 and at("lin") == "cafe": go("lin", "gym", now)
        if md == 1140 and at("lin") == "gym": go("lin", "away", now)
        if md == 420 and at("bo") == "away": go("bo", "cafe", now)
        if md == 900 and at("bo") == "cafe": go("bo", "trail", now)
        # background (exact port)
        for k, p in enumerate(bg):
            if now >= p["next_change"]:
                r = routes[k % 4]
                p["location"] = p["target"]
                step = seeded_roll(p["seed"], day_of(now), now // 18) % len(r)
                p["target"] = r[step]
                p["next_change"] = now + 18 + seeded_roll(p["seed"], day_of(now), now // 7) % 18
        agents = []
        for i in ["maya", "sam", "lin", "ama", "bo"]:
            a = ag[i]
            t = a["travel"]
            agents.append({"id": i, "name": a["name"], "location": a["location"], "activity": a["activity"],
                           "station": "street" if a["location"] == "transit" else "",
                           "activity_kind": ("riding_bus" if t and t["mode"] == "bus" else "commuting") if t else "",
                           "travel": dict(t) if t else None})
        bgs = [{"id": p["id"], "location": p["location"], "target": p["target"]} for p in bg]
        key = json.dumps([agents, bgs], sort_keys=True)
        if key != last:
            snaps.append({"minute": now, "agents": agents, "background": bgs})
            last = key
    return snaps


if __name__ == "__main__":
    out = build(int(sys.argv[1]) if len(sys.argv) > 1 else 1)
    json.dump(out, sys.stdout)
