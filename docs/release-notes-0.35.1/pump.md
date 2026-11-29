## Changes

- After a restart or power cut, a tank that reported full shortly before still counts as full: the pump refuses to start into it and the light shows blue, without asking. The "Tank may be full" question now only comes when that reading is too old to trust (the sensor went offline, or it is older than the sensor's offline window).

Goes with app 1.24.0 and tank 0.9.0 (unchanged). No wiring change, nothing to pair or set again.
