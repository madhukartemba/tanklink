// TankLink flow paddle: tells the tank sensor that water is pouring in.
//
// For an inlet pipe that enters the tank horizontally. The frame is
// zip-tied on top of the pipe, flush with its end. A solid paddle hangs on
// an axle just in front of the outlet. While the pump runs, the jet pushes
// the paddle forward; a magnet in the lever above the axle swings back under
// a reed switch sealed in the frame, and the contact closes. When the flow
// stops, gravity swings the paddle back.
//
// Output: a dry contact, normally open, closed while water flows. Wire it to
// the tank sensor's second float input (D3 and GND). See README.md.
//
// Coordinates: X along the pipe (water flows +X), Y along the axle, Z up.
// The pipe axis is the X axis; the pipe end is at x = 0.

/* [What to show] */
part = "assembly"; // [assembly, frame_a, frame_b, paddle]
// Show the paddle pushed by the water
flowing = false;

/* [Pipe] */
// Outer diameter of the inlet pipe (mm)
pipe_od = 33.4;

/* [Mechanism] */
// How far the paddle swings before it hits its stop (degrees)
swing = 35;
// Gap from the pipe end to the paddle's face (mm)
face_gap = 6;

/* [Hidden] */
// Fits: +0.2 mm snug (magnet, nut, screws), +0.3 mm moving (paddle
// on the axle, hub between the cheeks). The lever has 0.6 in its slot on
// purpose: it doesn't guide anything.
$fn = 48;
eps = 0.01;

D = pipe_od;

// Frame
W = 28;             // frame thickness along Y
slot_half = 5.6;    // half the gap the lever moves in
clamp_len = 36;     // length of the clamp along the pipe
// Axle: M3 x 25 socket head screw (stainless) + M3 nut, through both
// cheeks. The head sits flush in a pocket in the -Y face, the nut in a hex
// pocket in the +Y face; the screw ends flush with the nut.
axle_d_frame = 3.2; // snug (+0.2)
axle_d_arm = 3.3;   // moving (+0.3)
screw_len = 25;     // under the head
head_d = 5.7;       // socket head 5.5: snug
head_h = 3;
head_seat = -W / 2 + head_h;          // underside of the head (y)
nut_af = 5.7;       // M3 nut pocket, across flats: snug (nut 5.5)
nut_h = 2.4;
nut_seat = head_seat + screw_len - nut_h; // inner face of the nut (y)
// The hub fills the gap between the cheeks, 0.3 mm play each side.
hub_y0 = -slot_half + 0.3;
hub_y1 = slot_half - 0.3;

// The frame prints in two halves, split at its centre plane (y = 0). Each
// half has its half of the paddle's cavity, the reed tub and the cable
// tunnel open on top, so nothing needs a bridge or support. Both print with
// their outer face on the bed. The two M3 x 25 screws (axle and clamp
// bolt) go through snug holes in both halves, so they also line them up.
split_y = 0;
bolt_x = -18;                // between the zip-tie slots

// Paddle (all one 8 mm thick plate, prints flat)
T = 8;                       // thickness along X
Wi = 10;                     // lever width along Y
lever_r = 24;                // lever top, above the axle
blade_top = 10;              // blade starts this far below the axle
Bw = max(16, 0.75 * D);      // blade width: most of the jet
px = face_gap + T / 2;       // axle position
pz = D / 2 + 8;              // axle height: above the pipe
blade_bot = -D / 2 - 3 - pz; // below the pipe's bottom (relative to the axle)

// Magnet: 8 mm disc, axis along X, in an open slot at the lever top.
// The slot fits an 8 x 3; an 8 x 2 fits too (epoxy fills the rest).
mag_d = 8;
mag_t = 3;
mag_depth = mag_d + 0.6;     // slot depth from the lever top
mag_r = lever_r - mag_depth + mag_d / 2; // magnet centre

// Reed housing over the lever top at full swing (lever frame)
gap_mag = 1.5;
h_z0 = lever_r + gap_mag;
h_floor = 1.0;
h_z1 = h_z0 + 6;
h_half = 13;
tub_half = 12;               // reed (~14 mm glass) and its solder joints

// Stops (relative to the axle): the lever rests on one bar and hits the other
bar_r = 2.5;
bar_h = 12;
function rot(p, a) = [p[0] * cos(a) - p[1] * sin(a), p[0] * sin(a) + p[1] * cos(a)];
rest_bar = [T / 2 + bar_r, bar_h];
flow_bar = rot([-(T / 2 + bar_r), bar_h], swing);

// Clamp: 90 degree V on top of the pipe, fits ~16 to ~50 mm pipes
v_depth = W / 2 - 1;
v_apex = (0.3536 * D <= v_depth)
    ? 0.7071 * D
    : sqrt(D * D / 4 - v_depth * v_depth) + v_depth;
saddle_top = v_apex + 8;
saddle_bot = v_apex - v_depth;
bolt_z = v_apex + 4.4;       // clamp bolt: above the V, below the cable tunnel

// ---------- helpers ----------

module xz_extrude(h) {
    rotate([90, 0, 0]) linear_extrude(height = h, center = true) children();
}

module y_cyl(d, h, p) {
    translate([p[0], 0, p[1]]) rotate([90, 0, 0]) cylinder(d = d, h = h, center = true);
}

module at_axle() { translate([px, 0, pz]) children(); }

// the paddle's 3D pose: a = swing angle, bottom forward
module posed(a) { at_axle() rotate([0, -a, 0]) children(); }

// ---------- frame ----------

module lever_2d() {
    hull() {
        circle(d = T);
        translate([-T / 2, 0]) square([T, lever_r - T / 2]);
        translate([0, lever_r - T / 2]) circle(d = T);
    }
    translate([-T / 2, -blade_top - 2]) square([T, blade_top + 2]);
}

module housing_2d() {
    rotate(swing) translate([-h_half, h_z0]) square([2 * h_half, h_z1 - h_z0]);
}

module frame_2d() {
    offset(r = 2) offset(r = -2)
    offset(r = -2) offset(r = 2) {
        // clamp
        translate([-clamp_len, saddle_bot]) square([clamp_len, saddle_top - saddle_bot]);
        // cheeks around the axle
        hull() {
            translate([px, pz]) circle(r = 8);
            translate([-2, pz]) square([px + 12, max(saddle_top, pz + 10) - pz]);
        }
        // top: back of the clamp, the reed housing, the front post
        hull() {
            translate([px, pz]) housing_2d();
            translate([-clamp_len, saddle_top - 4]) square([clamp_len, 4]);
            translate([px + T / 2 + 1.5, pz]) square([6, lever_r + 4]);
        }
    }
}

// everywhere the lever can be, plus 1 mm
module sweep_2d() {
    offset(r = 1)
        for (a = [-2 : 2.5 : swing + 2]) translate([px, pz]) rotate(a) lever_2d();
}

module frame() {
    difference() {
        union() {
            difference() {
                xz_extrude(W) frame_2d();
                xz_extrude(2 * slot_half) sweep_2d();
            }
            for (b = [rest_bar, flow_bar]) y_cyl(2 * bar_r, 2 * slot_half + 2, [px + b[0], pz + b[1]]);
        }
        // axle and clamp bolt: M3 x 25, head pocket in the -Y face, nut
        // pocket in the +Y face
        for (p = [[px, pz], [bolt_x, bolt_z]]) {
            y_cyl(axle_d_frame, W + 2, p);
            translate([p[0], head_seat, p[1]]) rotate([90, 0, 0]) cylinder(d = head_d, h = W);
            translate([p[0], nut_seat, p[1]]) rotate([-90, 0, 0]) rotate([0, 0, 30])
                cylinder(d = nut_af / cos(30), h = W, $fn = 6);
        }
        // V over the pipe, the whole length (keeps the jet's path clear too)
        translate([-clamp_len - 1, 0, 0]) rotate([90, 0, 90])
            linear_extrude(clamp_len + px + 30)
                polygon([[0, v_apex], [80, v_apex - 80], [-80, v_apex - 80]]);
        // zip-tie / hose-clip slots, 9 x 3 mm, across the top of the V
        for (x = [-9, -clamp_len + 9])
            translate([x - 4.5, -W, v_apex + 2]) cube([9, 2 * W, 3]);
        // reed tub, open on top (fill with epoxy)
        posed(swing) translate([-tub_half, -2, h_z0 + h_floor]) cube([2 * tub_half, 4, 20]);
        // cable tunnel from the tub out the back of the clamp
        let (a = rot([0, h_z0 + 3.5], swing))
            hull() {
                translate([px + a[0], 0, pz + a[1]]) sphere(d = 5);
                translate([-clamp_len - 3, 0, saddle_top - 4]) sphere(d = 5);
            }
    }
}

// the two printed parts
module half_space(lo, hi) { translate([-200, lo, -200]) cube([400, hi - lo, 400]); }

module frame_a() { intersection() { frame(); half_space(-W, split_y); } }
module frame_b() { intersection() { frame(); half_space(split_y, W); } }

// ---------- paddle ----------
// Relative to the axle, at rest.

module paddle() {
    difference() {
        union() {
            // lever + hub + stem
            hull() {
                y_cyl(T, Wi, [0, lever_r - T / 2]);
                y_cyl(T, Wi, [0, -blade_top - 2]);
            }
            // hub: wider than the lever, fills the gap between the cheeks
            translate([0, hub_y0, 0]) rotate([-90, 0, 0]) cylinder(d = T, h = hub_y1 - hub_y0);
            // blade, rounded corners
            hull() for (y = [-Bw / 2 + 4, Bw / 2 - 4], z = [blade_bot + 4, -blade_top - 4])
                translate([-T / 2, y, z]) rotate([0, 90, 0]) cylinder(r = 4, h = T);
        }
        y_cyl(axle_d_arm, 2 * W, [0, 0]);
        // magnet slot, open at the lever top: magnet lies flat, axis along X
        translate([-(mag_t + 0.2) / 2, -(mag_d + 0.2) / 2, lever_r - mag_depth])
            cube([mag_t + 0.2, mag_d + 0.2, mag_depth + 1]);
    }
}

// ---------- pipe (assembly view) ----------

module pipe() {
    color("SlateGray", 0.35) rotate([0, 90, 0]) translate([0, 0, -90]) difference() {
        cylinder(d = D, h = 90);
        translate([0, 0, -1]) cylinder(d = D - 6, h = 92);
    }
}

// ---------- output ----------

if (part == "frame_a") {
    rotate([90, 0, 0]) translate([0, W / 2, 0]) frame_a();      // -Y face down
} else if (part == "frame_b") {
    translate([0, 0, W / 2]) rotate([-90, 0, 0]) frame_b();     // +Y face down
} else if (part == "paddle") {
    rotate([0, -90, 0]) translate([T / 2, 0, 0]) paddle(); // flat, blade face down
} else if (part == "assembly") {
    color("WhiteSmoke") frame_a();
    color("Gainsboro") frame_b();
    color("SteelBlue") posed(flowing ? swing : 0) paddle();
    pipe();
}
