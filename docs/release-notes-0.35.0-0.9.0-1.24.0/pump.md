## Changes

- The pump's standby light now shows the selected tank: green when it's ready to fill, blue when full, yellow when the almost-empty float is down, white when not known (offline or not heard since the pump started).
- A tank that was full when it last reported, but hasn't reported since (after a power cut or restart, or while the sensor is offline), no longer blocks a start outright or gets filled blind. The app asks first; on the pump button the first 1 s hold shows amber, and a second hold within 10 s starts the pump.
- A schedule due right after a restart waits for the tank's first report, then starts, or is skipped if the tank was full.

Goes with app 1.24.0 and tank 0.9.0. Update the pump and the app together for the "tank may be full" question. No wiring change, nothing to pair or set again.
