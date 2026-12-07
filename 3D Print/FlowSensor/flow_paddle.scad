// TankLink flow paddle: tells the tank sensor that water is pouring in.
//
// For an inlet pipe that enters the tank horizontally. The frame is
// clamped on top of the pipe, flush with its end. A paddle hangs on an axle
// just in front of the outlet. While the pump runs, the jet pushes the
// paddle forward; a magnet in the lever above the axle swings back toward
// a reed switch in a tunnel inside the frame, and the contact closes. When
// the flow stops, gravity swings the paddle back: six M3 nuts at the bottom
// of the blade give it the weight.
//
// Output: a dry contact, normally open, closed while water flows. Wire it to
// the tank sensor's second float input (D3 and GND). See README.md.
//
// Coordinates: X along the pipe (water flows +X), Y along the axle, Z up.
// The pipe end is at x = 0; a 1" pipe's axis is the X axis.
//
// Magnet and reed: the magnet is a flat disc in the lever top, its faces
// toward the pipe and away from it. At the stop it points at the end of a
// straight tunnel that runs back through the middle of the frame (y = 0,
// between the two halves) and out of its back face. The reed lies in the
// tunnel on its cable and slides along it: the further in, the stronger
// the field at the stop. The field only grows as the paddle swings out, so
// there is no dead spot and no second "on" position.
//
// Bench numbers (8 x 3 N52 magnet, 2 x 14 mm reed, the magnet's edge toward
// the middle of the glass): closes at about 12 mm, opens at about 16 mm.

/* [What to show] */
part = "assembly"; // [assembly, frame_a, frame_b, paddle]
// Show the paddle pushed by the water
flowing = false;
// Pipe shown in the assembly. The parts are made for a 1" pipe (33.4) and
// fit about 21 to 48 mm.
pipe_od = 33.4;
// Reed shown in the assembly: front of the glass, mm along the tunnel from
// the magnet at the stop
reed_at = 9;

/* [Hidden] */
// Fits: +0.2 mm snug (magnet), +0.4 for the screws through the frame and for
// the nuts (they are pressed in), +0.5 for the paddle turning on its screw.
// The hub has 0.5 mm play each side between the cheeks. Clearance around the
// moving lever is 2 mm so dirt and scale can't jam it (1.5 mm just in front
// of the tunnel), 1.6 mm at its sides.
$fn = 48;
eps = 0.01;

D0 = 33.4;          // the parts are designed around a 1" pipe
swing = 40;         // paddle swing to its stop (degrees)
face_gap = 8;       // pipe end to the paddle's face (mm)
sweep_gap = 2;      // clearance around the moving lever
reed_gap = 1.5;     // the same, in front of the tunnel
reed_wall = 1.0;    // frame wall between the lever's path and the tunnel

// Frame
W = 28;             // frame thickness along Y
slot_half = 6.8;    // half the gap the lever moves in. W/2 - slot_half is a
                    // whole number of 0.2 mm layers, so the cheek faces
                    // land on a layer line
clamp_len = 36;
// Axle and clamp bolt: M3 x 25 socket head screws (stainless) + M3 nuts.
// The head sits flush in a pocket in the -Y face, the nut in a hex pocket in
// the +Y face; the screw ends flush with the +Y face.
axle_d_frame = 3.4; // +0.4: printed holes come out small
axle_d_arm = 3.5;   // +0.5: the paddle turns on the screw, and its hole
                    // prints lying down, so the top of it sags
screw_len = 25;
head_d = 6.0;       // socket head 5.5: clearance, the screw pulls it in
head_h = 3;
head_seat = -W / 2 + head_h;
nut_af = 5.9;       // M3 nut 5.5 across flats: +0.4, pressed in by hand
nut_h = 2.4;
nut_room = 0.5;     // extra depth: the pocket's ceiling is a bridge and sags
nut_seat = W / 2 - nut_h - nut_room;
mouth = 0.4;        // chamfer at the pocket mouths (first layers squash in)
split_y = 0;        // the frame prints in two halves, split here
bolt_x = -18;

// Paddle (relative to the axle, at rest). It prints lying on its back
// (+X): the lever and the blade share that face.
T = 7;              // lever thickness along X
Tb = 6;             // blade thickness along X
Wi = 10.4;          // lever width along Y: the magnet and 1.1 mm walls
neck_w = 6;         // narrower between the hub and the top: less weight
                    // above the axle, so gravity pulls it back harder
back_x = T / 2;     // the back face
face_x = back_x - Tb;   // the blade's face (pipe side)
hub_d = 6;          // hub rings around the axle: the only part that
hub_half = slot_half - 0.5; // touches the cheeks (0.5 play each side)
blade_top = 11;     // blade starts this far below the axle
blade_bot = -42;
Bw = 24;            // blade width along Y
rim = 4;            // rim on the pipe side: top edge and both sides
rim_t = 2;
px = face_gap - face_x;  // axle position
pz = D0 / 2 + 8;

// Magnet: 8 x 3 disc, axis along X, printed into the lever top. The paddle
// prints back face down, so print height = back_x - x. The closed pocket
// runs from pocket_z0 to pocket_z1 print height: pause after the layer that
// ends at pocket_z1 and drop the magnet in.
mag_d = 8;
mag_t = 3;
r_m = 26;           // magnet centre above the axle
top_h = 5.5;        // the lever top runs r_m +- top_h
roof = 0.8;         // plastic over the magnet, on the pipe side
pocket_z1 = T - roof;
pocket_z0 = pocket_z1 - (mag_t + 0.2);
mag_x = back_x - pocket_z0 - mag_t / 2;   // it lies on the pocket floor

// Weight: six M3 nuts (stainless), three stacks of two side by side at the
// bottom of the blade, dropped in at the same pause as the magnet. Steel at
// the far end swings the paddle back far better than plastic, so the paddle
// can print at low infill. The pockets end at pocket_z1 like the magnet's,
// so the blade has a pad on its face over them, as thick as the lever.
wt_stacks = 3;
wt_pitch = nut_af + 1.0;                  // flats facing each other, 1 mm walls
wt_ac = nut_af / cos(30);                 // across corners, up and down
wt_z = blade_bot + 1.2 + wt_ac / 2;       // centres: 1.2 mm above the bottom edge
wt_z0 = pocket_z1 - (2 * nut_h + 0.2);    // print height of the pocket floors
wt_pad = 1.2;                             // the pad reaches this far past the pockets

function rot(p, a) = [p[0] * cos(a) - p[1] * sin(a), p[0] * sin(a) + p[1] * cos(a)];
function top_at(a) = rot([0, r_m], a);        // lever top centre at angle a
function mag_at(a) = rot([mag_x, r_m], a);    // magnet centre at angle a
top_r = norm([T / 2, top_h]);                 // lever top corners from top_at

// Tunnel: straight, at y = 0. Its axis runs through the magnet's centre at
// the stop, 20 degrees shallower than the magnet's axis, back to the frame's
// back face. Its front end is a closed cone, reed_wall from the lever's path.
tilt = 20;
c_hat = rot([-1, 0], swing - tilt);           // along the tunnel, toward the back
tun_d = 6.0;
tip_r = 0.8;
cone = tun_d / 2 - tip_r;
mag_stop = [px, pz] + mag_at(swing);
function tun_at(s) = mag_stop + s * c_hat;
function s_at_x(x) = (x - mag_stop[0]) / c_hat[0];
wall_dist = T / 2 + mag_x + reed_gap + reed_wall;   // magnet centre to the tunnel side of the wall
s_tip = max((wall_dist + tip_r * sin(tilt)) / cos(tilt),
            (wall_dist + tun_d / 2 * sin(tilt)) / cos(tilt) - cone) + 0.05;
s_exit = s_at_x(-clamp_len - 2);

// Stops (relative to the axle): the lever rests on one bar and hits the other
bar_r = 3;
bar_h = 12;
rest_bar = [T / 2 + bar_r, bar_h];
flow_bar = rot([-(T / 2 + bar_r), bar_h], swing);

// Clamp: 90 degree V on top of the pipe
v_depth = W / 2 - 1;
function apex(d) = (0.3536 * d <= v_depth) ? 0.7071 * d
    : sqrt(d * d / 4 - v_depth * v_depth) + v_depth;
v_apex = apex(D0);
saddle_top = v_apex + 8;
saddle_bot = v_apex - v_depth;
bolt_z = v_apex + 4.4;
pipe_z = v_apex - apex(pipe_od);   // where a pipe of pipe_od sits
// the back face is tall enough for the tunnel and 3 mm over it
back_top = tun_at(s_at_x(-clamp_len))[1] + (tun_d / 2 + 3) / cos(swing - tilt);

// ---------- helpers ----------

module xz_extrude(h) {
    rotate([90, 0, 0]) linear_extrude(height = h, center = true, convexity = 8) children();
}

module y_cyl(d, h, p) {
    translate([p[0], 0, p[1]]) rotate([90, 0, 0]) cylinder(d = d, h = h, center = true);
}

module at_axle() { translate([px, 0, pz]) children(); }

// the paddle's 3D pose: a = swing angle, bottom forward
module posed(a) { at_axle() rotate([0, -a, 0]) children(); }

// cone or cylinder on the tunnel's axis, from s0 to s1, radius r0 to r1
module along_c(s0, s1, r0, r1) {
    p = tun_at(s0);
    translate([p[0], 0, p[1]]) rotate([0, atan2(c_hat[0], c_hat[1]), 0])
        cylinder(r1 = r0, r2 = r1, h = s1 - s0);
}

// ---------- frame ----------

module lever_2d() {
    hull() {
        translate([0, r_m]) offset(r = 1) square([T - 2, 2 * top_h - 2], center = true);
        translate([0, -blade_top - 1]) circle(d = T);
    }
}

module tunnel() {
    along_c(s_tip, s_tip + cone, tip_r, tun_d / 2);
    along_c(s_tip + cone - eps, s_exit, tun_d / 2, tun_d / 2);
}

module frame_2d() {
    offset(r = 2) offset(r = -2)
    offset(r = -2) offset(r = 2) {
        // clamp
        translate([-clamp_len, saddle_bot]) square([clamp_len, saddle_top - saddle_bot]);
        // cheeks around the axle
        hull() {
            translate([px, pz]) circle(r = 8);
            translate([-2, pz]) square([px + 10, saddle_top + 1 - pz]);
        }
        // cover: over the lever top's path and the tunnel, the front post
        hull() {
            for (a = [0 : 5 : swing]) translate([px, pz] + top_at(a))
                circle(r = top_r + sweep_gap + 3);
            translate(tun_at(s_tip + cone)) circle(r = tun_d / 2 + 3);
            translate([-clamp_len, saddle_top - 4]) square([clamp_len, back_top - saddle_top + 4]);
            translate([px + T / 2, pz + 4]) square([2 * bar_r + 4, r_m - 4]);
        }
    }
}

// everywhere the lever can be from -2 degrees to a1
module lever_path_2d(a1 = swing + 2) {
    a0 = -2;
    n = ceil((a1 - a0) / 2.5);
    for (i = [0 : n - 1]) hull() {
        translate([px, pz]) rotate(a0 + i * (a1 - a0) / n) lever_2d();
        translate([px, pz]) rotate(a0 + (i + 1) * (a1 - a0) / n) lever_2d();
    }
}

// the lever's cavity: the path plus the clearance
module sweep_2d() {
    zone = 7;   // in front of the tunnel the gap is reed_gap
    difference() {
        offset(r = sweep_gap) lever_path_2d();
        translate(tun_at(s_tip + 1)) circle(r = zone);
    }
    // only up to the stop here: the stop bar holds the lever back
    intersection() {
        offset(r = reed_gap) lever_path_2d(swing);
        translate(tun_at(s_tip + 1)) circle(r = zone);
    }
}

module frame() {
    difference() {
        union() {
            difference() {
                xz_extrude(W) frame_2d();
                xz_extrude(2 * slot_half) sweep_2d();
            }
            for (b = [rest_bar, flow_bar]) y_cyl(2 * bar_r, 2 * slot_half + 4, [px + b[0], pz + b[1]]);
        }
        // axle and clamp bolt
        for (p = [[px, pz], [bolt_x, bolt_z]]) {
            y_cyl(axle_d_frame, W + 2, p);
            // head pocket, chamfered mouth
            translate([p[0], head_seat, p[1]]) rotate([90, 0, 0]) cylinder(d = head_d, h = W);
            translate([p[0], -W / 2 + mouth, p[1]]) rotate([90, 0, 0])
                cylinder(d1 = head_d, d2 = head_d + 2 * mouth + 0.2, h = mouth + 0.1);
            // nut pocket, chamfered mouth
            translate([p[0], nut_seat, p[1]]) rotate([-90, 0, 0]) rotate([0, 0, 30])
                cylinder(d = nut_af / cos(30), h = W, $fn = 6);
            translate([p[0], W / 2 - mouth, p[1]]) rotate([-90, 0, 0]) rotate([0, 0, 30])
                cylinder(d1 = nut_af / cos(30), d2 = (nut_af + 2 * mouth + 0.2) / cos(30), h = mouth + 0.1, $fn = 6);
        }
        // V over the pipe, the whole length (keeps the jet's path clear too)
        translate([-clamp_len - 1, 0, 0]) rotate([90, 0, 90])
            linear_extrude(clamp_len + px + 40, convexity = 2)
                polygon([[0, v_apex], [80, v_apex - 80], [-80, v_apex - 80]]);
        // hose clamp / zip-tie slots, 9 x 3 mm, across the top of the V
        for (x = [-9, -clamp_len + 9])
            translate([x - 4.5, -W, v_apex + 2]) cube([9, 2 * W, 3]);
        tunnel();
    }
}

module half_space(lo, hi) { translate([-200, lo, -200]) cube([400, hi - lo, 400]); }

module frame_a() { intersection() { frame(); half_space(-W, split_y); } }
module frame_b() { intersection() { frame(); half_space(split_y, W); } }

// ---------- paddle ----------

// blade outline in (y, z)
module blade_2d() {
    hull() for (y = [-Bw / 2 + 4, Bw / 2 - 4], z = [blade_bot + 4, -blade_top - 4])
        translate([y, z]) circle(r = 4);
}

// rim on the pipe side: along the top and both sides, open at the bottom so
// the water leaves downward
module rim_2d() {
    difference() {
        blade_2d();
        offset(r = -rim_t) blade_2d();
        translate([-Bw, blade_bot - 1]) square([2 * Bw, 5]);
    }
}

// (y, z) outline extruded along X from x0 to x1
module along_x(x0, x1) { translate([x0, 0, 0]) rotate([90, 0, 90]) linear_extrude(x1 - x0, convexity = 4) children(); }

// lever outline seen from behind (y, z): full width at the hub and the top,
// the neck between
module lever_yz_2d() {
    taper = (Wi - neck_w) / 2;
    z1 = hub_d / 2 + 1;
    z2 = r_m - top_h;
    polygon([[-Wi / 2, -60], [Wi / 2, -60], [Wi / 2, z1], [neck_w / 2, z1 + taper],
             [neck_w / 2, z2 - taper], [Wi / 2, z2], [Wi / 2, 60], [-Wi / 2, 60],
             [-Wi / 2, z2], [-neck_w / 2, z2 - taper], [-neck_w / 2, z1 + taper], [-Wi / 2, z1]]);
}

// closed magnet pocket, axis along X: the magnet goes in during a print pause
module mag_pocket() {
    translate([back_x - pocket_z1, 0, r_m]) rotate([0, 90, 0])
        cylinder(d = mag_d + 0.2, h = pocket_z1 - pocket_z0);
}

// the weight pockets in (y, z): hexagons, corners up and down
module wt_2d() {
    for (i = [0 : wt_stacks - 1])
        translate([(i - (wt_stacks - 1) / 2) * wt_pitch, wt_z]) rotate(90) circle(d = wt_ac, $fn = 6);
}

// closed weight pockets: the nuts go in during the same pause as the magnet
module wt_pockets() { along_x(back_x - pocket_z1, back_x - wt_z0) wt_2d(); }

module paddle() {
    difference() {
        union() {
            // lever and stem
            intersection() { xz_extrude(Wi) lever_2d(); along_x(-T, T) lever_yz_2d(); }
            // hub rings: the only faces that touch the frame
            translate([0, -hub_half, 0]) rotate([-90, 0, 0]) cylinder(d = hub_d, h = 2 * hub_half);
            along_x(face_x, back_x) blade_2d();
            along_x(face_x - rim, face_x + eps) rim_2d();
            // pad over the weight pockets
            along_x(back_x - T, face_x + eps) intersection() { blade_2d(); offset(r = wt_pad) hull() wt_2d(); }
        }
        y_cyl(axle_d_arm, 2 * W, [0, 0]);
        mag_pocket();
        wt_pockets();
    }
}

module magnet() { translate([mag_x, 0, r_m]) rotate([0, 90, 0]) cylinder(d = mag_d, h = mag_t, center = true); }

// the nuts, stacked on the pocket floors
module weights() {
    along_x(back_x - wt_z0 - 2 * nut_h, back_x - wt_z0) for (i = [0 : wt_stacks - 1])
        translate([(i - (wt_stacks - 1) / 2) * wt_pitch, wt_z]) difference() {
            rotate(90) circle(d = 5.5 / cos(30), $fn = 6);
            circle(d = 3);
        }
}

// reed in its sleeve on the end of the cable, slid in to reed_at
module reed_switch() {
    color("LightCyan", 0.8) along_c(reed_at, reed_at + 14, 1, 1);
    color("Goldenrod") along_c(reed_at - 1.5, reed_at + 17, 0.3, 0.3);
    color("Black") along_c(reed_at + 17, s_exit + 15, 2.2, 2.2);
}

// ---------- pipe (assembly view) ----------

module pipe() {
    color("SlateGray", 0.35) translate([0, 0, pipe_z]) rotate([0, 90, 0]) translate([0, 0, -90]) difference() {
        cylinder(d = pipe_od, h = 90);
        translate([0, 0, -1]) cylinder(d = pipe_od - 6, h = 92);
    }
}

// ---------- output ----------

if (part == "frame_a") {
    rotate([90, 0, 0]) translate([0, W / 2, 0]) frame_a();      // -Y face down
} else if (part == "frame_b") {
    translate([0, 0, W / 2]) rotate([-90, 0, 0]) frame_b();     // +Y face down
} else if (part == "paddle") {
    translate([0, 0, back_x]) rotate([0, 90, 0]) paddle();      // back face down
} else if (part == "assembly") {
    color("DimGray") frame_a();
    color("Gray") frame_b();
    posed(flowing ? swing : 0) { color("SteelBlue") paddle(); color("Red") magnet(); color("Silver") weights(); }
    reed_switch();
    pipe();
}
