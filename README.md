# Ada Flight Simulator

*Developed with the assistance of Claude Opus 5.5 (Anthropic).*

![F-16 over the Øresund Bridge](docs/images/bridge.jpg)

A flight simulator written in Ada with GtkAda and OpenGL, built on real-world
open data, anywhere on Earth:

* satellite imagery on worldwide terrain
* 3-D OpenStreetMap cities, forests, water and airports, streamed as you fly
* every airport and runway from OurAirports
* VOR/NDB navaids
* live METAR/TAF weather
* live air traffic: the real aircraft flying around you right now, from open ADS-B data
* city lights at night

Six aircraft are included: a Cessna 172, an F-16, a light helicopter and three
airliners in the 737-800, MD-82 and 747-400 classes with a glass cockpit and an
autopilot. Aircraft are data files.
The Øresund Bridge has a hand-tuned model. In Advent its pylon tops light up like
advent candles, one more each Sunday, all four until 1 January. They burn from 15:00 to
08:00 (follows the simulated date and time: Environment → Date and time).

| | |
| --- | --- |
| ![Copenhagen at night from the F-16 HUD](docs/images/night.jpg) | ![Cessna on the ILS to Copenhagen Kastrup, moving map](docs/images/panel.jpg) |
| Copenhagen's city lights through the F-16 HUD | Cessna on the ILS to Kastrup, with moving map |
| ![F-16 over the Alps near the Matterhorn](docs/images/alps.jpg) | ![Advent candles on the Øresund Bridge at dusk](docs/images/advent.jpg) |
| Anywhere on Earth: the Alps near the Matterhorn | The Øresund Bridge's advent candles at dusk |
| ![Cessna 172 on runway 22R at Copenhagen](docs/images/ekch.jpg) | ![737-class airliner on the ILS to Kastrup with glass cockpit](docs/images/glass.jpg) |
| Ready for take-off on runway 22R at Kastrup | 737 class on the ILS to Kastrup: autopilot, PFD, ND and EICAS |
| ![747-class airliner at sunset near the Øresund Bridge](docs/images/b747.jpg) | ![MD-82-class airliner over Malmö](docs/images/md82.jpg) |
| 747 class at sunset by the Øresund Bridge | MD-82 class over Malmö |
| ![Helicopter over Copenhagen](docs/images/heli.jpg) | |
| Light helicopter over central Copenhagen | |

| | |
| --- | --- |
| ![Animation: helicopter over Copenhagen, orbiting camera](docs/images/heli_anim.webp) | ![Animation: cars and trucks on the Øresund Bridge](docs/images/bridge_anim.webp) |
| Helicopter over Copenhagen | Traffic on the Øresund Bridge |

<sub>The screenshots and animations are taken in the simulator (`--shot`, `--movie`, see below). They contain Sentinel-2
cloudless imagery © EOX IT Services (CC BY-NC-SA 4.0) and OpenStreetMap data
© OpenStreetMap contributors (ODbL).</sub>

## Building and running

Requires GNAT, gprbuild, GtkAda (GTK3), libcurl, X11/GLX, PulseAudio and an OpenGL 3.3 GPU
(on Ubuntu: `gnat gprbuild libgtkada20-dev libcurl4-openssl-dev libgl-dev libx11-dev libpulse-dev`).
Video recording needs `ffmpeg`. Python 3 fetches the Øresund Bridge data on first run.

```sh
gprbuild -P flightsim.gpr
./bin/flightsim                                     # EKCH, runway into the live wind
./bin/flightsim --aircraft f16                      # same, in the F-16
./bin/flightsim --air 1500 --ils --map 15           # on an ILS approach, moving map open
./bin/flightsim --pos 55.592,12.775,110 --air 700   # near the Øresund Bridge
./bin/flightsim --airport KSFO --aircraft f16       # anywhere in the world
./bin/flightsim --aircraft f16 --pos 55.58,12.852,248 --air 550 \
    --orbit 22,4,28 --no-panel --shot bridge.png    # the screenshot above
```

Options:

| Option | Meaning |
| --- | --- |
| `--airport ICAO`, `--runway 04L` | start airport and runway (default: the runway most into the wind) |
| `--aircraft c172\|f16\|gripen\|heli\|b737\|md82\|b747` | file in `data/aircraft/` |
| `--ap` | airborne starts: autopilot and autothrottle on (with `--ils` also the approach) |
| `--air FEET` | start airborne before the runway |
| `--pos LAT,LON[,HDG]` | start anywhere |
| `--view cockpit\|chase\|orbit\|formation_view` | starting view |
| `--ils` | tune the ILS ahead |
| `--map NM` | open the moving map with this range |
| `--metar "RAW"` | fixed weather |
| `--station ICAO` | force a weather station |
| `--time-offset HOURS` | shift the clock |
| `--joystick NAME` | joystick name substring (default `WingMan`) |
| `--invert-throttle` | reverse the throttle lever |
| `--no-sound`, `--no-osm` | turn off sound or OSM scenery |
| `--traffic SPEC` | traffic and activity levels, e.g. `air=high,ships=off,labels=no` (see below) |
| `--size WxH`, `--msaa N` | window size, antialiasing samples (0 = off) |
| `--shot FILE.png` | screenshot mode: wait until the scenery is loaded, save the frame without status text, quit |
| `--orbit AZ,EL,DIST` | orbit camera: azimuth from behind the aircraft, elevation (degrees), distance (m) |
| `--orbit-rate DEG/S` | turn the orbit camera around the aircraft by itself |
| `--mission julgran` | start the julgransflygning at Ronneby, leading the formation (see Missions) |
| `--mission EKCH-ESDF` | start a flight with ATC from one airport to another, in the aircraft of `--aircraft` (see Missions) |
| `--slot 2..11` | your place in the formation (default 3: front row, right) |
| `--movie SECONDS[,FPS]` | with `--shot`: let the simulation run and save every frame (`FILE-0001.png` ...) at a fixed time step (default 15 fps), however slow the renderer is |
| `--no-panel` | hide the instrument panel |

`FLIGHTSIM_PROFILE=1` prints frame timing and every frame slower than 25 ms, with the time spent loading terrain, OSM and runways.

The repository contains no map data. Everything is downloaded on demand into
`cache/`: terrain, imagery and OSM tiles for the area you fly over, the
OurAirports database, and (in the background, on first start) the Øresund
Bridge from OpenStreetMap. The next visit loads in seconds.

### Menus

* **Simulation**: location / airport, reset, pause, quit.
* **Missions**: julgransflygning (fly in the formation, or watch it), flights with ATC (ready-made, or plan your own), end mission.
* **Aircraft**: choose an aircraft; gear and speed brake.
* **Environment**: date and time, weather, traffic and activity.
  * Date and time: calendar, UTC or local time, sunrise/noon/sunset/night for
    your position, and how fast time passes.
  * Weather: live from the nearest station or a chosen station, or a custom
    METAR, with example METARs.
  * Traffic and activity: a level (off, low, medium, high) for each kind of
    moving life around you, and callsign labels on or off. Saved in
    `~/.config/ada-flightsim/activity.cfg`.
* **View**, **Capture**, **Sound**, **Help**.
* **Navigation**: radios (NAV1 VOR/ILS with OBS, ADF), tune the ILS ahead,
  moving map.
* **Controls**: joystick calibration. It shows live axis bars, records each
  axis's range and centre, and lets you reverse an axis and set dead zone and
  expo. The result is saved per device in `~/.config/ada-flightsim/`.

The simulation pauses while a dialog is open. Alt+letter opens the menus.

### Missions

![Animation: the julgransflygning takes off from Ronneby and forms the Christmas tree, seen in the formation view](docs/images/julgran_takeoff.webp)

[Video: the take-off and join-up at normal speed (MP4, 55 s)](docs/videos/julgran_takeoff.mp4)

**Julgransflygning** (Christmas tree flight). In December, Swedish fighters fly
over the cities in the shape of a Christmas tree. Here eleven Gripen-class
fighters fly this year's round with all lights on: from Ronneby over Bornholm,
Ystad, Trelleborg, Køge and Copenhagen, up the Øresund coast past Helsingør to
Ängelholm, then Helsingborg, Landskrona and Malmö, and inland over Höllviken,
Malmö Airport, Höör, Hässleholm and Kristianstad back to Ronneby (714 km). They
fly at 300 kt and 1500 ft. The star leads, rows of two, three and four follow,
and the trunk is last.

* **Lead the formation** (Missions menu, or `--mission julgran`). You are the
  star at the front, in a Gripen on the runway at Ronneby, with the ten
  wingmen lined up in trail behind you. They follow you up, close into the tree
  after take-off, and drop back into trail to land behind you at the end. Yellow
  lights in the sky mark the leg ahead and a tall orange beacon the next town;
  the box on the left gives the distance and heading, your height and speed
  against 1500 ft and 300 kt, and when you will reach the next timetable point.
  Passing a town reports your time against the timetable. R starts again.
* **The flight controller talks you round.** Ronneby tower clears you for
  take-off and gives the first heading; on the way the controller calls the
  next town with its distance and heading every 20 km, tells you to turn,
  climb, descend or change speed when you drift off, reports each town against
  the timetable, and clears you to land at Ronneby (with a gear check). The
  calls are always shown on screen and spoken in English: by
  [Piper](https://github.com/rhasspy/piper) when it is installed (a natural
  neural voice; a female English voice, en_US-kristin first, is picked from
  `~/.local/share/piper`), else by
  [espeak-ng](https://github.com/espeak-ng/espeak-ng) (`sudo apt install
  espeak-ng`). `~/.config/ada-flightsim/voice.cfg` can name the Piper program
  (`piper=...`) and voice (`model=.../voice.onnx`), and `pilot_model=` the
  voice of your own read-backs (else a male voice such as en_US-ryan when
  installed, or another installed voice). The calls come over the
  radio: a narrow band with static, crackles and the squelch opening and
  closing, mixed into the simulator's sound. F4 repeats the last call;
  Sound → Flight controller voice turns the voice off.
* **Let the autopilot fly the route.** A (autopilot), Y (autothrottle: set
  300 kt with F2/F3) and then D: the autopilot follows the route (RTE in the
  mode strip), turning at each town. 15 km from Ronneby it hands back to
  heading hold for you to land; T and D give the ILS.
* **Watch it** from the beach at Scaniabadet in Malmö (Missions menu). The
  formation comes down the coast from Landskrona and passes about a minute
  after the start.

Both set the clock from the timetable on the simulated day (take-off 13:10,
Rønne 13:30, Copenhagen 13:50, Ängelholm 14:04, Malmö 14:14, Hässleholm 14:30);
Environment → Date and time changes it. During a mission the C key has a fourth
view, the whole formation from outside; the orbit keys turn it and the zoom keys
move in and out.

### Flights with ATC

Fly from one airport to another with an air traffic controller on the radio
(listen only: you fly what you are told). Missions → Fly with ATC has
ready-made flights (Copenhagen – Ronneby, Göteborg – Copenhagen, Malmö – Visby,
Billund – Malmö, Arlanda – Copenhagen in the jumbo, Ronneby – Bornholm in the
Gripen, Roskilde – Ängelholm in the Cessna); Missions → Plan a flight with ATC
takes any two airports (ICAO codes) and any aircraft.

* **The route** goes over the VORs near the great circle, about one every
  130 km (NAV1 is tuned to the next one), at a cruise altitude for the
  distance and the aircraft: odd flight levels eastbound, even westbound
  (light aircraft: 3500 / 4500 ft).
* **The controller**: delivery gives the clearance (destination, first VOR,
  runway, initial climb, squawk), the tower the take-off clearance with the
  wind, departure the climb to cruise and the first heading. Further on comes
  a hand-off to the area controller, then the descent from the destination's
  approach controller at the top of descent, with QNH and the runway in use
  (into the wind). Radar vectors follow, by a downwind leg if you come from
  beyond the field, to an intercept 30° onto the final course. Then the ILS
  clearance (NAV1 is tuned to it) and the landing clearance with a gear check.
  It corrects your heading, your altitude and speeds above 250 kt below FL100.
  It sends you around when you fly over the runway without landing.
* **Talk back.** Enter reads back the clearance the controller is waiting
  for (shown at the bottom of the box), in your own voice on the radio. Leave
  it and the controller asks you to read back. Tab picks a request (descent,
  direct to the point after the next, a higher or lower level, another
  runway) and Enter sends it; the controller answers a few seconds later.
* **The weather at the destination.** Its own METAR is fetched at the start
  and again before the descent: the runway into its wind, its QNH, and a line
  in the box with wind, visibility, ceiling and the crosswind on the runway.
  Below minimums (ILS: 200 ft and 550 m; a visual approach: 1000 ft and 5 km)
  the controller tells you and asks for your intentions: Tab gives "divert"
  (to the nearest airport with an ILS) or "approach anyway"; with no answer
  it diverts you. In gusty or strong wind you get a wind check on short final.
  Plan a flight also offers made-up weather: a gusty crosswind at the
  destination, low cloud and rain, or fog at the destination.
* **Other aircraft on the frequency.** The real aircraft around you (live
  air traffic, see below) share the radio: now and then, when it is quiet,
  the controller clears one of them to climb, descend, fly direct to a VOR or
  change frequency, or one checks in, and they answer in their own voices,
  with their radio callsigns ("Scandinavian four seven two", "Speedbird").
  The last exchange is shown under the box. When one comes within 9 km and
  1500 ft of you, the controller gives you a traffic advisory: clock position,
  distance, direction, height and type; Enter answers "looking out".
* **The score**: touchdown sink rate, distance from the centre line and past
  the threshold, corrections, go-arounds and missed read-backs, out of 100. R flies the flight
  again.
* **The autopilot** (A, Y, then D) flies the route, the altitudes and the
  speeds the controller gives, slows for the approach as far as the flaps
  allow, and captures the ILS by itself. Take off, set the flaps and gear for
  the approach, and land it from 100 ft.

### The route on the moving map

On a flight with ATC and in the Christmas tree formation, the moving map (N)
shows the route in magenta: the legs flown dim, the active leg bright, a
dashed line straight to the next point, and the names of the points. The
bottom right corner has the next point with its true bearing, distance and
time at the present speed. The approach comes on the map when the controller
starts your descent, and a diversion redraws the route. On every flight the
yellow dots are the track you have flown.

### Night flights

Missions → Plan a flight with ATC has a time of day: as the clock is, day,
sunset (into the night) or night. The clock is moved to the nearest one at
the departure airport; "Use real time" in the menu sets it back to now.

* **Landing light**: Ctrl+L (or the View menu) turns it on and off. It lights
  the runway, the ground, buildings and trees ahead of the nose.
* **The moon** stands where it really is, with its real phase. A high full
  moon lights the ground and glitters on the sea; at new moon or under an
  overcast it is dark.
* **The gauges** of the six-pack panel are lit dim and red in the dark.
* **The logbook** notes a night landing.

### Taxiing with ground control

A flight with ATC starts on the apron. Read back the clearance (Enter), and
Enter again asks for taxi. The ground controller gives a route with the real
taxiway names ("runway 22R via L, Z, A, A1, hold short of runway 12/30").
Green lights show the way as far as you are cleared, and a red bar where to
stop: reading back "cross runway" or "line up and wait" turns it green.
Entering a runway without that is a runway incursion and costs 10 points.
The moving map shows the taxiways, the route and the next turn. Miss a turn
and you get a new route. Taxi at 20 kt or so, 10 in the turns; the rudder
steers the nosewheel, sharply when slow. After the landing you are taken to
the apron in the same way.

The taxiways, their names and the aprons are from OpenStreetMap; the stand and
the holding points are worked out from them, and are not the real ones. At an airport
without taxiways on the map, with `--no-osm` and in the helicopter, the
flight starts on the runway. Missions → Flights with ATC: start on the apron
or on the runway chooses; so does the planning dialog.

### Landing challenge

Missions → Landing challenge... has ten approaches, from a calm morning at
Rønne in the Cessna, over low cloud, a night at Visby, London City's 1500 m
and a mountain field in Norway, to a gusty crosswind at Billund, an engine
failure at Arlanda, the jumbo in the rain and foehn at Innsbruck. Each has
its own aircraft, weather and hour. You start on the final approach, trimmed,
with gear and flaps out, and fly it to the full stop. With a joystick, the
throttle stays as trimmed until you move the lever.

The box shows the distance, the slope and the centre line, and then the
score out of 100: 40 for a soft touchdown, 20 for the centre line, 25 for the
touchdown point (300 m in; 150 m on a short runway) and 15 for a straight
roll without bouncing. Off the runway gives 40 at most, a crash 0. After a
go-around only the next landing counts. The best scores are kept in
`~/.config/ada-flightsim/landing.cfg`. R R flies it again; your own weather
and time come back when the challenge ends. `--mission landing-7` starts
number 7.

### Helicopter missions

Missions → Helicopter: four missions for the light helicopter, each with its
own weather, flown from a nearby airport against a par time:

* **Air ambulance**: land in a field at Taastrup by a road accident, then
  on the round pad on the roof of Rigshospitalet, 72 m above the street.
* **Rescue in the Baltic**: hover 8 to 28 m over a life raft south of
  Bornholm while three people are winched up, then land at the hospital in
  Rønne.
* **Forest fire at Ronneby**: hover low over a lake until the bucket is full,
  fly half a tonne of water to the fire and drop it with Enter. Three good
  drops put it out.
* **Spare parts to Horns Rev**: the deck of the wind farm's platform, 30 m
  above the North Sea, in a gale.

You cannot see straight down from a helicopter, so close to the place a small
display shows it from above, nose up: the circle is where to be, the line
where you drift in the next 3 seconds, the blue dot where the water would
land, and the bar the height with its limits in green. Passengers and water
weigh, and the helicopter needs more collective. After a landing, lower the
collective and wait.

The score is out of 100: 40 for the time, 30 for soft landings (or few
drops), 30 for the right place. The best scores are kept in
`~/.config/ada-flightsim/heli.cfg`. R R starts the mission again;
`--mission heli-2` starts number 2. The raft, the accident and the fire are
invented; the lake, the forest, the hospitals and the platform's place are real.

### Failures and emergencies

Missions → Failure: an engine failure or an engine fire, now or just after
take-off, a hydraulic failure, or "surprise me" (one of them some time in the
first 15 minutes in the air). A red warning comes at the top of the screen.

* **Engine failure.** In a twin the left engine stops: half the thrust, and
  the live engine yaws the nose towards the dead one, so hold it with the
  rudder. In a single the propeller only windmills: glide to a field or a
  runway.
* **Engine fire.** The engine stops and the fire bell rings. F11 fires the
  extinguisher. A fire left burning for four minutes destroys the aircraft.
* **Hydraulic failure.** The flaps stay where they are, and G lets the gear
  fall down by its own weight (the alternate extension, 25 s). Land fast and
  flat, with a long runway.
* **Mayday.** In a flight with ATC, Tab offers "MAYDAY" (or "pan pan" for the
  hydraulics) as the first request. The controller gives you priority and a
  heading to the nearest airport (or your destination if it is close). There
  are no corrections after that, and only the landing itself is scored.

A failure comes back after R (reset); Missions → Failures: none clears it.

### Logbook

Every flight is written down by itself, from take-off to the full stop (or
the crash): date, aircraft, from and to (the airport, or the position), time
in the air, distance, highest altitude, landings, the sink rate at
touchdown, and notes (a flight with ATC and its score, a night landing, a failure, the
Christmas tree formation). A flight cut short by a reset, another airport or
another aircraft is kept as "not finished" if it was in the air for more
than a minute. Missions → Logbook... shows the totals, the hours per
aircraft and the flights, newest first. The file is
`~/.config/ada-flightsim/logbook.csv` (`;`-separated), for a spreadsheet.

### Live air traffic

Real aircraft around you, from the open ADS-B network at
[adsb.lol](https://adsb.lol) (no account needed). It is live data: it shows what
is flying right now, whatever date and time the simulator is set to.

* Low, medium and high show up to 12, 40 or 120 aircraft within 25, 60 or
  120 nm. The positions are refreshed every 10 s; in between, each aircraft
  moves along its track and blends smoothly onto the next report.
* Airliners, wide-bodies, business jets, light aircraft, fighters and
  helicopters, chosen from the ADS-B category and aircraft type. The tail
  colour follows the airline.
* Navigation lights, red beacons, white strobes, and landing lights below
  10,000 ft. At night they are visible from far away.
* Labels next to aircraft within 25 km: callsign, type, altitude and speed.
* On the moving map, TCAS style: relative altitude in hundreds of feet.

### Life on the Øresund Bridge

Cars, vans, lorries and buses drive in both directions on two lanes each,
keeping their distance and overtaking on the left lane. Three-car Øresund trains
run on the lower deck, inside the open steel truss, every 25, 10 or 5
minutes (low, medium, high). Head and tail lights and lit train windows show
at night.

### Cars on the roads

Cars, vans, lorries and buses drive on the OpenStreetMap roads around you,
anywhere on Earth: busy motorways, quieter side streets, one-way streets in
their direction, on the right. They keep their distance to the car ahead. At
night their head and tail lights fill the roads. Tunnels and road bridges are
left out for now.

### Ships and ferries

* Car ferries on the real ferry routes from OpenStreetMap, anywhere on Earth:
  the simulator reads the ferry lines from zoom-10 vector tiles around you.
  Short crossings like Helsingør–Helsingborg run all day; long routes see a
  ship now and then.
* Cargo ships on shipping lanes from `data/sea/lanes.txt` (so far the deep-water
  route through the Øresund, under the bridge's main span). Add your own lanes
  there.
* Masthead, side and stern lights and lit decks at night.

### Airport details and effects

* Low: rotating white/green airport beacons, and PAPI lights at every lit
  runway end. They show two white and two red on a 3° approach, all white when
  too high and all red when too low.
* Medium: 900 m approach lights with crossbar and sequenced flashers (the
  "rabbit") on runways of 2 km and more, and wind socks at the thresholds that
  point downwind and fill out with the METAR wind and gusts.
* High: the clouds are reflected in the sea and lakes.

### Joystick

The Linux joystick API (`/dev/input/js*`) is read directly. The simulator
picks the device whose name contains `WingMan` (change with `--joystick`). It
ignores devices with "Android" in the name and reconnects when a stick is
plugged in. Axes are mapped by type, so other sticks work too. Keyboard and
joystick inputs add together. For the throttle, the input that moved last wins.

| WingMan input | Action |
| --- | --- |
| stick | ailerons and elevator (F-16: roll rate and g command) |
| twist | rudder and nosewheel steering |
| throttle lever | throttle (F-16: the last 5 % lights the afterburner) |
| trigger (1) | wheel brakes (also releases the parking brake) |
| button 2 | cycle view |
| buttons 3 / 4 | flaps up / down |
| buttons 5 / 6 | trim nose down / up |
| button 7 | screenshot |
| hat | look around in the cockpit, orbit in orbit view |

### Keys

| Key | Action |
| --- | --- |
| Arrows / keypad | elevator and ailerons (Down = pull) |
| Z / X | rudder and nosewheel steering |
| PgUp/PgDn, + / - | throttle |
| Home / End | elevator trim |
| F / Shift+F | flaps down / up |
| G (or Ins) | landing gear up / down |
| Del | speed brake; airliners: spoilers off → armed → flight detent |
| Backspace | thrust reversers (on the ground) |
| / | autobrake off / low / medium / max |
| A, Y | autopilot, autothrottle on / off |
| D | approach: follow the ILS (localizer, then glide slope) or VOR course; in a mission first the route |
| F4 | repeat the flight controller's last call |
| Enter, Tab | flights with ATC: read back the clearance or send a request; pick a request |
| Enter | forest fire mission: drop the water |
| F5 / F6, F7 / F8 | autopilot heading -/+ 1°, altitude -/+ 100 ft |
| 9 / 0, F2 / F3 | autopilot vertical speed -/+ 100 fpm, speed -/+ 1 kt |
| B (hold), P | wheel brakes, parking brake |
| C | view: cockpit, chase, orbit (J L I K U O moves the orbit camera) |
| Q / E | look left / right (cockpit) |
| T | tune the ILS of the runway ahead |
| , / . | NAV1 course (OBS) |
| N | moving map: 5 / 15 / 40 nm / off |
| V, W, H | instrument panel, TAF, help |
| S or F12 | screenshot (PNG in `captures/`) |
| F9 | start / stop video recording (MP4 with sound) |
| F11 | engine fire extinguisher |
| Ctrl+L | landing light on / off |
| M | mute |
| < / > | volume down / up (Sound → Volume... also sets the engine sound against the radio) |
| [ ] | time of day -1 h / +1 h |
| 1 2 4 | simulation rate |
| Space | pause |
| R, R | reset to the start (press R twice within 3 s) |
| Esc, Ctrl+Q | close help, quit |

## The aircraft

**Cessna 172.** A six-pack panel plus a NAV1 CDI (with glide slope and DME), a
tachometer and an ADF needle on the heading indicator.

**F-16C.** Relaxed-stability fly-by-wire:
* The stick commands load factor (up to 9 g / -3 g) and roll rate (280°/s).
* There is an angle-of-attack limiter at 25° and a yaw damper.
* With the gear down it uses gentle takeoff and landing gains.

It has a turbofan with spool-up and afterburner, Mach drag rise and reduced
supersonic lift, retractable gear and a speed brake. Gear-up landings are
survivable when gentle. The HUD shows:
* flight path marker, pitch ladder
* airspeed and altitude tapes, heading
* Mach, g, peak g, AoA
* ILS bars and DME
* AB, gear and speed-brake status

**Gripen C class** (delta-canard fighter). The same fly-by-wire laws and HUD as
the F-16 (9 g / -3 g, 260°/s roll, AoA limit 26°), with a lighter airframe, a
smaller engine (54 kN dry, 80 kN with afterburner) and a low-aspect-ratio delta.
It is the aircraft of the julgransflygning mission.

**Airliners** (737-800, MD-82 and 747-400 classes).
* Glass cockpit:
  * PFD: attitude, speed and altitude tapes with the autopilot bugs, vertical
    speed, heading, ILS diamonds and radio altitude.
  * ND: the moving map.
  * Engine and system display: N1 per engine, flaps, gear, spoilers, autobrake.
* Flap detents with slats.
* Spoilers: in the flight detent, or armed so they deploy on touchdown.
* Thrust reversers, autobrake and a yaw damper.
* On the runway they start with their take-off flaps set: 737 flaps 5, MD-82
  flaps 11, 747 flaps 10. Rotate at about 145 kt with a moderate pull to about
  8° nose-up. Above 11° the tail scrapes the runway.
* They are named "class" and painted in a neutral scheme: these are models of
  the types, not of any airline.

**Autopilot** (all aeroplanes). Toggle with A; the mode strip at the top shows
active modes in green and armed modes in white.
* Lateral: heading select (HDG), or LOC/NAV, which follows the NAV1 ILS
  localizer or a VOR course.
* Vertical: altitude hold (ALT), vertical speed (V/S) with altitude capture,
  and glide slope (G/S).
* Autothrottle (Y) holds the selected speed.
* D arms the approach: the localizer is captured from an intercept heading,
  then the glide slope.
* In a mission, D first makes the autopilot follow the mission's route (RTE);
  pressing D again arms the approach. In a flight with ATC it also flies the
  altitudes and (with the autothrottle) the speeds the controller gives.
* There is no autoland: the autopilot hands over at 100 ft.
* A firm stick input disconnects the autopilot; moving the throttle disconnects
  the autothrottle.
* Speed and stall protection keep the aircraft out of trouble.

**Light helicopter** (Bell 206 class). A rotor model rather than wings:
* The collective (throttle lever, PgUp/PgDn) sets the rotor thrust.
* The cyclic (stick) tilts the rotor disc, and the helicopter follows the tilt.
* The pedals (twist, Z/X) work the tail rotor. More collective yaws the nose
  right, so you need left pedal.
* You get extra lift above about 10 kt (translational lift) and close to the
  ground (ground effect).
* Sinking fast at low speed drops you into your own downwash: the vortex ring
  state, which sounds the warning horn.
* Above about 120 kt the retreating blade stalls, which limits the top speed.
* Stability augmentation (`sas` in `heli.acf`, 0 to 1) turns the stick into an
  attitude command and the pedals into a yaw-rate command, so it can be flown
  with a joystick. Set it to 0 for the raw rotor.
* It lands on skids, anywhere. The panel shows rotor rpm and torque, and you
  hear the blade slap.

Aircraft are plain text files in `data/aircraft/`: mass, aerodynamic
derivatives, engine, gear contact points, control laws and instruments.
Copy one to make a new aircraft.

## Data sources

| What | Source | Licence |
| --- | --- | --- |
| Elevation | AWS Terrain Tiles (Terrarium, Mapzen/Tilezen) | open (various, see AWS registry) |
| Ground imagery | EOX Sentinel-2 cloudless 2020 | CC BY-NC-SA 4.0, © EOX IT Services, contains modified Copernicus Sentinel data |
| Night lights | NASA GIBS VIIRS Black Marble | NASA, public |
| Buildings, forests, water, airports, roads | OpenStreetMap vector tiles by OpenFreeMap (OpenMapTiles schema) | ODbL, © OpenStreetMap contributors |
| Øresund Bridge | OpenStreetMap via Overpass (`tools/fetch_osm.py`, run automatically) | ODbL, © OpenStreetMap contributors |
| Airports, runways, navaids | OurAirports | public domain |
| Weather | NOAA Aviation Weather Center METAR/TAF | US government, public |
| Live air traffic | [adsb.lol](https://adsb.lol) ADS-B API | ODbL |

The imagery licence does not allow commercial use, so neither does running the
simulator with it. Please respect the fair-use rules of the free tile services
(OpenFreeMap, Overpass, EOX, AWS, NASA GIBS).

There is no free worldwide ILS database. The simulator therefore generates an
ILS for long, lit, paved runways at medium and large airports. These are
marked "(synthetic)" and their frequencies are invented.

## Architecture

```
src/
  flightsim.adb   main: GTK window, menus, input, frame tick, command line
  menus.*         menu bar and dialogs (location, time, weather, radios, joystick calibration)
  sim.*           simulator core: aircraft, controls, clock, cameras, render passes, lightning
  aircraft.*      data-driven 6-DOF flight model, FBW control laws, engines, gear, turbulence
  weather.*       METAR parser, live METAR/TAF (background task), multi-station blending,
                  turbulence intensity
  terrain.*       global quadtree of Web-Mercator tiles (zoom 7-14) with LOD; worker tasks
                  download and build meshes; night-light textures; ground height queries
  vector_tiles.*  OSM vector tiles around the aircraft: buildings, trees (instanced), water,
                  taxiways/aprons, street lights; built by worker tasks
  mvt.*           Mapbox Vector Tile (protobuf) decoder
  nav.*           VOR / NDB / synthetic ILS, NAV1 and ADF radios, needle and DME maths
  autopilot.*     autopilot and autothrottle (HDG, LOC/NAV, ALT, V/S, G/S, speed)
  failures.*      engine failure, engine fire, hydraulics: arming, warnings, extinguisher
  taxiways.*      taxiway network from the map tiles, routes, holding points
  ground_control.* taxi route followed, runway crossings, incursions, new routes
  taxi_lights.*   green lights along the route, red stop bar
  landing_challenge.* the landing challenges: approaches, score
  heli_missions.* the helicopter missions: steps, winch, bucket, fire, score
  heli_scene.*    raft, ambulance, decks, fire and smoke for them
  best_scores.*   best scores in a small file
  logbook.*       the pilot's logbook: flights detected and written, the report
  traffic.*       live air traffic (ADS-B from adsb.lol): polling task, dead reckoning, drawing
  traffic_models.* procedural airliners, business jets, helicopters for traffic
  movers.*        vehicles moving along lanes (bridge, roads, sea routes), car following
  vehicle_models.* cars, vans, lorries, buses, trains, ferries, cargo ships
  sea_life.*      ferry routes from zoom-10 vector tiles (background task), shipping lanes
  activity.*      traffic and activity levels (dialog, config file, --traffic)
  json_lite.*     small JSON reader for web APIs
  shapes.*        building blocks for procedural models (loft, plate, rod)
  scenery.*       runways (procedural markings and lights), Øresund Bridge, shared shaders
  sky.*           solar position, lighting, sky dome, METAR cloud layers
  precip.*        rain and snow particles
  plane_model.*   procedural 3-D aircraft (Cessna, F-16) with moving surfaces, afterburner
  hud.*           six-pack + CDI panel, F-16 HUD, moving map, text overlays (Cairo)
  hud_layer.*     composites the Cairo overlay into the GL frame
  airports.*      OurAirports database (airports, runways, navaids)
  geo.*, math3d.* geodesy (WGS84, ECEF, ENU, tiles) and vector maths
  meshes.*, shaders.*, triangulate.* (ear clipping with holes), render_ctx.*, gl.ads
  native_gl.*, glx_shim.c   native X11/GLX output
  joystick.*, joy_shim.c    Linux joystick input and calibration
  sound.*, snd_shim.c       synthesised sound: piston and jet engines, wind, rain, thunder, horn
  capture.*, cap_shim.c     PNG screenshots, MP4 recording through ffmpeg
  net.*, net_shim.c, image_io.*, gtk_extras.*
data/aircraft/   aircraft definitions (c172, f16, heli, b737, md82, b747)
data/sea/        shipping lanes (hand-made)
tools/fetch_osm.py   builds cache/scenery/<region>.osf from Overpass (--bridges-only on
                     first run; without it also buildings and airport ways for --no-osm)
tests/               headless tests: flight models, METAR, vector tiles, navigation, elevation, clouds, advent dates
```

Design choices made with the whole world in mind:

* **Geodesy.** The aircraft state is geodetic with a local NED frame
  (transport-rate corrected). Rendering uses a floating origin: each frame is
  drawn in an East-North-Up frame centred on the camera.
* **Tiles everywhere.** Terrain, imagery, night lights and OSM all use z/x/y
  tiles, built by Ada worker tasks and uploaded on the main thread.
* **One ground.** Buildings, trees and water are placed using the same
  triangle interpolation as the rendered terrain mesh. That mesh is flattened
  at airports, so wheels, runways and taxiways agree.
* **Two depth passes.** Far (0.8-400 km) and near (0.35-800 m) passes keep a
  24-bit depth buffer precise.
* **Native GLX.** GTK3's `GtkGLArea` reads every frame back to the CPU (30-40
  fps here). The simulator therefore renders into its own X child window: 60
  fps with vsync and 4x MSAA. Wayland runs through XWayland.

## Tests

```sh
gprbuild -P tests/tests.gpr
./bin/fdm_test && ./bin/metar_test && ./bin/mvt_test && ./bin/nav_test && ./bin/cloud_test && ./bin/advent_test && ./bin/traffic_test && ./bin/ap_test && ./bin/route_test && ./bin/atc_test && ./bin/failure_test && ./bin/logbook_test /tmp/logbook-test.csv && ./bin/night_test && ./bin/landing_test /tmp/landing-test.cfg && ./bin/taxi_test && ./bin/heli_test /tmp/heli-test.cfg
```

`mvt_test` downloads one OpenStreetMap vector tile into `cache/` the first time.

## Roadmap ideas

- [x] Joystick input and calibration, cockpit look-around
- [x] Sound, screenshots and video recording
- [x] Menus: date and time, weather, location, radios
- [x] Worldwide OSM scenery (buildings, forests, water, airports, street lights)
- [x] Night city lights, lit windows
- [x] Terrain to zoom 14 with detail texture
- [x] Navigation: VOR/NDB/ILS, CDI, ADF, moving map
- [x] Weather: station blending, rain/snow, turbulence, lightning and thunder
- [x] Data-driven aircraft; F-16 with fly-by-wire and HUD
- [ ] Roads and rail as geometry, bridges from OSM everywhere, PAPI / approach lighting systems
- [ ] Volumetric clouds, wind shear, icing
- [x] Autopilot and autothrottle, glass cockpit, airliners
- [ ] Flight plans, ATIS from METAR, autoland
- [ ] Force feedback, rudder pedals, mouse look, stereo sound
- [x] Helicopter; live air traffic, ships, road and bridge traffic
- [ ] More aircraft, multiplayer

## Acknowledgements

The development of this flight simulator has been assisted by Claude Opus 5.5
(Anthropic).

## Licence

The source code is released under the [MIT licence](LICENSE).
Map, terrain, imagery, airport and weather data are not part of the repository;
they are downloaded at runtime and stay under their own licences (see Data sources).

The screenshots in `docs/images/` are not MIT: they show Sentinel-2 cloudless
imagery and OpenStreetMap data, so they are licensed CC BY-NC-SA 4.0
(imagery © EOX IT Services, contains modified Copernicus Sentinel data;
map data © OpenStreetMap contributors, ODbL).
