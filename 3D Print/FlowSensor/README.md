# Flow paddle (inlet flow sensor)

A paddle hangs just in front of the tank's inlet pipe. While the pump runs, the jet pushes it forward, and a magnet in its lever closes a reed switch that sits in a tunnel inside the frame. It gives the tank sensor's second float input a plain on/off "water is arriving" signal, with no power and nothing inside the pipe.

For an inlet pipe that **enters the tank horizontally**. One set of parts fits pipes from about 21 to 48 mm outer diameter (½" to 1½"). It is made for a 1" pipe.

| No flow | Water flowing |
| --- | --- |
| ![rest](flow_paddle_rest.png) | ![flowing](flow_paddle_flowing.png) |
| ![section, no flow](flow_paddle_section_0.png) | ![section, flowing](flow_paddle_section_40.png) |

The bottom row is cut through the middle. The red block is the magnet, seen edge-on. The reed lies in the tunnel that runs from just behind the magnet's stop out of the back of the frame.

## How it works

- The frame is clamped on top of the pipe, flush with its end. The paddle hangs on an M3 axle with its face 8 mm in front of the outlet.
- The jet pushes the blade forward until the lever hits a stop at 40°. The magnet at the top of the lever swings back toward the closed end of the tunnel, and the reed's contact **closes**.
- When the flow stops, gravity swings the paddle back and the contact **opens**.

It's a **normally-open dry contact, closed while water flows**. With no flow it draws no current. While the pump runs it draws about 70 µA through the input's pull-up.

### The magnet and the reed

On the bench, an 8 × 3 N52 magnet with its edge toward the middle of a 2 × 14 mm reed closed it at about 12 mm and let it go at about 16 mm (from the magnet's centre). With its flat face toward the middle of the glass it did nothing: the field then magnetises both blades the same way, so they don't pull together.

In the sensor the magnet lies flat in the lever. At the stop, its face points straight down the tunnel at the end of the reed, which is the strongest way round. The field at the reed only grows as the paddle swings out, so there's no dead spot and no second "on" position.

The reed slides in the tunnel on its cable. Pushed all the way in is the normal setting. For a reed like the bench one:

| Paddle | Reed |
| --- | --- |
| Hanging | Open: the field is about 3× below the point where it lets go |
| Swinging out, about 33° | Closes |
| At the stop, 40° | Closed: about 2× the field it needs |
| Swinging back, about 23° | Opens |

The gap between closing and opening means a paddle that wobbles in a weak jet doesn't make the switch chatter. Each millimetre the reed is pulled back cuts the field at the stop by about a fifth. A reed up to about 1.5× less sensitive than the bench one still closes, just later in the swing.

### Flow

- **Flow to close the switch:** roughly 5 L/min on ¾", 6 L/min on 1" and 8 L/min on 1¼". A domestic pump gives 30–100 L/min.
- **Return:** gravity swings the paddle back: the blade below the axle outweighs the magnet above it. Printed at 20% infill, the paddle weighs about 6.5 g and pulls back from the stop with about a third of a solid paddle's force. At the point where the switch opens, gravity's pull back is still about 2–3× the axle's friction. A paddle printed at 10% has been tried and swings back; 20% gives a little more margin.
- **Splash:** a 4 mm rim runs along the top and both sides of the blade, open at the bottom. Water that would run up the blade or spray sideways leaves downward in one stream instead. This keeps the frame and the axle dry, so nothing grows there.

All of this is calculated, not measured. Check it on the real pipe.

## Which files to print

`stl/FrameA.stl`, `stl/FrameB.stl`, `stl/Paddle.stl`. To change something, open `flow_paddle.scad` in OpenSCAD:
- Set `part` to `frame_a`, `frame_b` or `paddle` and export STL.
- `part = "assembly"` with `flowing = true` shows the paddle pushed; `pipe_od` changes the pipe shown.

## Printing

- **PETG or ASA, black or another dark colour.** Not PLA: it softens in a sun-heated tank. A dark part lets no light through, so algae can't grow on it.
- 0.2 mm layers, 4 walls. **No supports.**
- **Frame A and Frame B:** 40% infill. They are the two halves of the frame, split down the middle. Each lies on its outer face as exported. The edge around that face is rounded (1.5 mm), ending in a 45° chamfer at the bed so it prints cleanly. The tunnel and the paddle's cavity are open grooves in the top face. The only bridges are the small ceilings over the screw-head and nut pockets. The nut pockets are 0.5 mm deeper than the nuts, so a sagging ceiling doesn't stop a nut going in. Frame A has a 5.5 mm "MT" engraved 0.6 mm into its outer face, the one on the bed. Frame B has "FLOW · V1" engraved the same way. Both need the Avenir Next font (it comes with macOS) to export.
- **Paddle: 20% infill.** It lies on its back as exported. Gravity alone swings it back, with no weights (see Flow above). The rim prints as a plain upright wall.

### The magnet goes in during the print

The magnet lies in a closed pocket in the lever top. The printer pauses so you can drop it in, then prints over it.

1. In Cura: **Extensions → Post Processing → Modify G-Code → Add a script → Pause at height**.
2. Set **Pause at: Layer Number** and **Pause Layer: 30**. That is the last layer printed before the pause; Cura counts from 0. With 0.2 mm layers it ends at 6.2 mm.
3. In the preview, check that the pocket in the lever top is open and full depth (8.2 mm across, 3.2 mm deep) when the pause comes, and that the next layer starts covering it. If your first layer isn't 0.2 mm, pick the layer that does this.
4. When it pauses, put a dab of superglue in the pocket and press the magnet in flat. Either face can be up. The glue stops it from jumping to the nozzle.
5. Resume. The printer covers the magnet with 0.8 mm of plastic.

## Parts

| Part | Notes |
| --- | --- |
| 2 × M3 × 25 socket head screw + M3 nut, **stainless (SS304 / A2)** | One is the axle, the other bolts the halves together at the clamp. The heads sit flush in round pockets in Frame A, the nuts in hex pockets in Frame B (5.9 mm, chamfered mouth). The screws end flush with Frame B's face. A plain steel axle will rust and the paddle will stick. |
| 8 × 3 mm N52 disc magnet, axially magnetised | Printed into the paddle. The numbers above are for this magnet. A weaker one (N35, 8 × 2) would close the switch later or not at all. |
| Glass reed switch, normally open, 2 × 14 mm (10–15 AT) | The same kind as the bench test. |
| 2-core cable, round, **at most 4.5 mm across** | The reed slides into a 6 mm tunnel on it. |
| Thin heat-shrink, about 1.5 mm | Over the back solder joint |
| Thin-wall heat-shrink, about 6 mm (2:1) | The sleeve that holds the reed, the joints and the cable end together. Not the thick glue-lined kind: it won't fit the tunnel. |
| **Neutral-cure** silicone | Seals the tunnel's mouth. Not the vinegar-smelling (acetoxy) kind: its acid corrodes solder and copper. |
| Superglue, threadlocker (or nail polish) | Magnet, screws |
| 2 stainless hose clamps (≤ 8 mm wide), or zip ties | Clamp to the pipe. Zip ties go brittle in sunlight after a few years. |

## The reed on its cable

The reed slides in the tunnel on its cable, so the reed, both joints and the end of the cable become one slim piece, at most about 5 mm across anywhere.

Hold each lead with pliers right next to the glass while you cut or bend it, so the glass doesn't crack.

1. **Front lead** (the end that goes toward the magnet): cut it to 2 mm and leave it straight. It carries the magnet's field into the reed.
2. **Back lead:** cut it to about 4 mm.
3. Strip both cores of the cable. Slide the 1.5 mm heat-shrink onto one core, solder that core to the back lead in a straight line, and shrink the tube over the joint.
4. Lay the other core along the glass so its bare end reaches the front lead, and solder it there. Keep this joint small: the front end goes into the narrow tip of the tunnel.
5. Slide the sleeve over everything, from the tip of the front lead to about 1 cm onto the cable's sheath, and shrink it.

## Assembly

1. **Close up the frame** (the reed goes in afterwards):
   - Lay the paddle's hub in Frame A's cavity, over the axle hole.
   - Press the two nuts into Frame B's hex pockets.
   - Put Frame B on Frame A.
   - Put threadlocker on both screws, push them in from Frame A's side, and tighten until the heads are flush.
   - Check that the paddle swings freely and drops back from the stop on its own: only the thin rings around the axle touch the frame. If it stays out, it's rubbing.
2. **Slide the reed in:** push it, front lead first, into the round hole near the top of the frame's back face, until it stops at the tunnel's closed end.
3. **Test** with a multimeter across the cable:
   - Open with the paddle hanging.
   - Closed with the paddle pushed to its stop.
   - Open again before the paddle is halfway back.

   If it stays closed after the paddle swings back, pull the cable out 2 mm and test again. If it doesn't close at the stop even with the reed all the way in, the reed needs a stronger field than this magnet gives: use a more sensitive reed (a lower AT number).
4. **Seal:** fill the tunnel's mouth around the cable with silicone. The tunnel slopes down toward the back, so tape the cable to the frame until the silicone has set, or the reed can slide back.
5. **Mount:**
   - Set the frame on top of the pipe with its front face flush with the pipe end, and clamp it through the two slots. It must sit on top so the paddle hangs straight down.
   - Run the cable down the back of the frame and along the pipe, and tie it to the pipe. Leave a drip loop where it leaves the pipe.

## Not getting stuck (it isn't serviced once fitted)

- A stainless axle in a loose hole (3.5 mm for the 3 mm screw). Only two thin rings around the axle touch the frame, with 0.5 mm play each side, so a little scale can't bind large faces.
- 2 mm clearance around the lever's edges (1.5 mm just in front of the tunnel) and 1.6 mm at its sides. The cavity is open at the bottom, so dirt falls out.
- The magnet is sealed in plastic. The reed is sealed in the tunnel.
- The rim keeps spray off the axle and the frame.

## Other orientations

This version relies on gravity to swing the paddle back, so the pipe has to be roughly horizontal (tilted up to about 20° is fine). A pipe that ends pointing down would need a spring. A small stainless torsion spring on the axle gives an even pull across the whole swing; a magnet "spring" doesn't, because the pull between magnets changes too steeply with distance.

## Wiring

Connect the two cable wires to the tank sensor's **D3 and GND**, the "almost empty" float input (see [`tank_node/WIRING.md`](../../tank_node/WIRING.md)). Add a 100 nF capacitor across D3 and GND to stop a bouncing contact from waking the sensor over and over.

**Firmware:** in the app, set the sensor's second input to **Flow sensor** (Tank sensors → the sensor). The tank firmware needs nothing new: it sends D3's level as before, and the pump reads it as "water arriving" (D3 low). The full float stays on D2. What the pump does with it (`pump_node/main/pump_flow.c`, `docs/PROTOCOL.md`, *Flow sensors*):

- It stops the pump when no water arrives within the time set (2 minutes by default) or when the water stops arriving, so the pump doesn't run dry. Each sends an alert. With a flow sensor on every tank this check is always on.
- With a flow sensor on every tank, you don't select the tank before a fill: the pump sees which tank the water goes to and follows it. Auto-fill selects its own tank. A schedule or auto-fill whose water goes to another tank stops, with an alert.
- A tank that gets water and reads full stops the pump, even if it isn't the selected tank.
- Water arriving for a minute with the pump off raises an alert (a stuck starter, or another source), and the pump sends Stop again if it had just stopped.
