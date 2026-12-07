# Flow paddle (inlet flow sensor)

A solid paddle hangs just in front of the tank's inlet pipe. While the pump runs, the jet pushes it forward and it closes a reed switch. It gives the tank sensor's second float input a plain on/off "water is arriving" signal, with no power and nothing in the pipe.

For an inlet pipe that **enters the tank horizontally**.

| No flow | Water flowing |
| --- | --- |
| ![rest](flow_paddle_rest.png) | ![flowing](flow_paddle_flowing.png) |

## How it works

- The frame is zip-tied on top of the pipe, flush with its end. The paddle hangs on an M3 axle with its face 6 mm in front of the outlet.
- The jet pushes the blade forward until the lever hits a stop at 35°. The magnet in the lever above the axle swings back under the reed switch, which is sealed in the frame, and the contact **closes**.
- When the flow stops, gravity swings the paddle back to hanging straight down, and the contact **opens**.
- Water dripping off the pipe end after the pump stops falls straight down and misses the paddle, so the switch opens at once.

It's a **normally-open dry contact, closed while water flows**. With no flow it draws no current. While the pump runs it draws about 70 µA through the input's pull-up.

**How much flow it needs:** the force from the jet grows with the square of the flow. The blade covers about ¾ of the jet's width and all of its height.
- On a 1" pipe it swings fully from roughly **8–10 L/min**. A domestic pump gives 30–100 L/min, which pins it hard against the stop.
- At full pump flow the push is about 50× what gravity needs, so it doesn't flutter.

These are estimates; check them on the real pipe.

**Strength:** the paddle is one solid 8 mm plate and the frame is a solid block. There are no thin walls.

## Which files to print

Pick the set nearest your pipe's **outer** diameter. The V clamp tolerates a few mm either way.

| Pipe OD | Typical pipe | Files |
| --- | --- | --- |
| 21.3 | ½" PVC / GI, ¾" CPVC (22.2) | `FrameA_D21`, `FrameB_D21`, `Paddle_D21` |
| 26.7 | ¾" PVC / GI, 1" CPVC (28.6) | `FrameA_D26`, `FrameB_D26`, `Paddle_D26` |
| 33.4 | 1" PVC / GI | `FrameA_D33`, `FrameB_D33`, `Paddle_D33` |
| 42.2 | 1¼" PVC / GI | `FrameA_D42`, `FrameB_D42`, `Paddle_D42` |

For any other size, open `flow_paddle.scad` in OpenSCAD, set `pipe_od`, set `part` to `frame_a`, `frame_b` or `paddle`, and export STL. `part = "assembly"` with `flowing = true` shows it pushed.

## Printing

- **PETG or ASA.** Not PLA: it softens in a sun-heated tank.
- 0.2 mm layers, 4 walls, 40% infill. Use 100% infill for the paddle: a heavier paddle returns more firmly.
- **Frame A and Frame B** are the two halves of the frame, split down the middle. Each lies on its outer face as exported, with its half of the paddle's cavity, the reed tub and the cable channel open on top. No supports: the only bridges are the small round ceilings over the screw-head and nut pockets.
- In one piece, the frame would need supports inside the paddle's cavity, the reed tub and the cable tunnel, and they couldn't be removed.
- **Paddle:** lies flat as exported, no supports.

## Parts

| Part | Notes |
| --- | --- |
| 2 × M3 × 25 socket head screw + M3 nut, **stainless (SS304 / A2)** | One is the axle, the other bolts the two frame halves together at the clamp; together they also line the halves up. Heads sit flush in round pockets in half A, nuts in hex pockets in half B; the screws end flush with the nuts. A plain steel axle will rust in the tank and the paddle will stick. |
| 8 mm disc magnet, 2 or 3 mm thick, axially magnetised | Stands upright in the slot at the top of the lever, flat faces toward and away from the pipe. The slot fits an 8 × 3; an 8 × 2 is held by the epoxy. If the reed stays closed with the paddle hanging, the magnet is too strong: try the 8 × 2, or a 6 × 3. |
| Glass reed switch, normally open, ~14 mm glass body | The common 2 × 14 mm type (10–15 AT) |
| 2-core cable, Ø ≤ 4.5 mm | Runs through the frame to the tank sensor |
| Epoxy (5-minute is fine) | Seals the reed switch and the magnet |
| 2 zip ties (≤ 8 mm wide) or thin hose clips | Clamp |

## Assembly

1. **Magnet:** put a drop of epoxy in the slot at the top of the lever and push the magnet in **upright**, with its flat faces toward and away from the pipe. Either face can point to the pipe: a reed switch doesn't care about polarity. Cover it with epoxy.
2. **Frame, cable and axle:** lay the cable in the channel in half A, from the back of the clamp up into the reed tub, leaving about 3 cm of cable sticking out of the tub. Lay the paddle's hub in A's cavity, lined up with the axle hole. Put half B on top. Push the two M3 nuts into B's hex pockets. Put a drop of threadlocker (or nail polish) on the end of each M3 × 25 screw, push them in from A's round pockets, and tighten until the heads are flush. The paddle turns on the axle screw and should swing freely: the hub has 0.3 mm of play each side.
3. **Reed:** solder the cable to the reed's leads (bend the leads ≥ 2 mm from the glass, holding the lead with pliers between the bend and the glass). Lay the reed in the tub, which is open on top: flat on the floor, **along the tub**, with the glass centred on the tub's middle. Check with a multimeter that it closes when you push the paddle to its stop and opens when it hangs, then fill the tub with epoxy. The epoxy also seals the seam between the halves there.

   When the paddle is pushed fully, the magnet ends up about 8 mm under the middle of the reed, with its axis (through the flat faces) running along the reed. A reed closes on a field along its length, so this is the strongest way to drive it.
4. **Mount:** set the clamp on top of the pipe with its **front face flush with the pipe end**. Zip-tie it through the two slots. Make sure it sits on top: the paddle must hang straight down.
5. **Check:** with a multimeter, the switch should read open when the paddle hangs and closed when you push it forward to its stop.

## Other orientations

This version relies on gravity to swing the paddle back, so the pipe has to be roughly horizontal (tilted up to about 20° is fine). A pipe that ends pointing down needs a spring.

A magnet "spring" is a poor fit:
- The force between two magnets changes very steeply with distance. It's strong near the stop and almost nothing across the rest of the swing, so it either holds the paddle shut or barely returns it.
- The second magnet would sit close to the reed switch and could hold it closed.

A small stainless torsion spring on the axle gives an even pull across the whole swing. That's the way to go if a down-pointing version is needed.

## Wiring

Connect the two cable wires to the tank sensor's **D3 and GND**, the "almost empty" float input (see [`tank_node/WIRING.md`](../../tank_node/WIRING.md)). Add a 100 nF capacitor across D3 and GND to stop a bouncing contact from waking the sensor over and over.

**Firmware:** the tank sensor's float modes today read D3 as an almost-empty float or a second tank. There is no "flow" mode yet. Until there is, the pump will treat this switch as a float.
