# GalaxiaXR

An iPhone AR app for FRC teams. Point your phone at the field, and GalaxiaXR lines up a virtual
copy of the field **from the AprilTags it sees**, then draws your robot where it *thinks* it is
next to where it *should* be. You can walk around the robot while it drives and see path
following, odometry drift and vision problems right on the carpet.

Built for iPhone 17 Pro Max (works on any iPhone with ARKit; LiDAR models are more accurate).

## What it does

**Field alignment from AprilTags**
- Detects FRC 36h11 tags with the AprilTag 3 library on every camera frame (about 15 per second).
- Solves each tag's pose, sharpens the range with LiDAR depth when it agrees, and places it in
  ARKit's world.
- Fits the official WPILib field layout to everything it has seen: a weighted 4-DOF fit
  (yaw + position, ARKit already knows which way is down) with outlier rejection. One tag
  is enough to start. More tags, further apart, makes it tighter.
- Keeps refining as you walk (fixes ARKit drift), or lock it in place.
- Quality readout ("4 tags · ±1.8 cm") and a per-tag breakdown.
- **Practice field survey:** shows which tags are mounted away from the official spot, and
  exports a WPILib layout JSON with what the phone measured.
- No tags? Place the field by hand at full size, or as a 1:20 **tabletop** model.

**Robot vs. target**
- Connects straight to the robot over NetworkTables 4 (no laptop needed), or to a simulator.
- Solid robot at the actual pose, see-through "ghost" at the target pose, and a line between them
  that turns yellow/red as the error grows.
- Live error card: distance, heading, forward/left offset in the robot's frame, 10 s RMS and max,
  and a sparkline with your limit drawn in.
- Floating label above the robot in AR.
- Vibrates when the error passes your limit.
- Planned path (PathPlanner/Choreo trajectories) and the trail the robot actually drove.
- Extra pose topics as colored markers: vision estimates, other robots, game pieces.
- Bumper color follows the alliance from FMS info; shows Disabled/Auto/Teleop/E-stop.

**Tools**
- **Measure:** tap the floor for field coordinates, tap twice for a distance.
- **Send:** tap the floor to publish a `struct:Pose2d` to `/GalaxiaXR/TapTarget`. Have your robot
  drive there to test go-to-pose code.
- **Sessions:** record everything, replay it on the field with a scrubber and 0.25×–2× speed,
  share it, or export a CSV of actual vs. target with errors.
- **Screen recording** of the AR view.
- **Demo robot** so you can try everything with no robot.
- Hide virtual objects behind real ones (LiDAR occlusion).

## Data it reads

| What | Default topic | Types |
| --- | --- | --- |
| Robot pose | `/AdvantageKit/RealOutputs/Odometry/Robot` | `struct:Pose2d`, `struct:Pose3d`, `double[]` |
| Target pose | `/PathPlanner/targetPose` | same |
| Planned path | `/PathPlanner/activePath` | `struct:Pose2d[]`, `double[]` |
| Alliance / mode | `/FMSInfo/IsRedAlliance`, `/FMSInfo/FMSControlData` | |

Change any of them in **Settings → Data**. When connected, the picker lists every pose topic the
robot publishes. Poses use the WPILib blue-origin field frame.

If you set a target yourself, publish it from robot code, for example with AdvantageKit:

```java
Logger.recordOutput("Odometry/Robot", drive.getPose());
Logger.recordOutput("Drive/TargetPose", targetPose); // then pick this topic in the app
```

## Build and run

You need a Mac with Xcode 16 or newer and an Apple ID (a free one works for your own phone).

```sh
brew install xcodegen
git clone https://github.com/DavidMasin/GalaxiaXR.git
cd GalaxiaXR
xcodegen generate
open GalaxiaXR.xcodeproj
```

In Xcode: select the **GalaxiaXR** target → *Signing & Capabilities* → pick your team. Plug in the
iPhone, select it as the run destination and press Run. The first time, allow the developer
certificate on the phone (Settings → General → VPN & Device Management) and turn on Developer Mode
if iOS asks.

Every push is built and tested by GitHub Actions (see `.github/workflows/build.yml`).

## Using it at the field

1. Join the robot's Wi-Fi. In Settings, enter your team number (or the simulator's IP).
2. Point the phone at an AprilTag. The field appears. Look at two or three more tags on different
   walls until the pill says *Good* or *Excellent*.
3. Optional: lock the alignment from the Align menu.
4. Enable the robot and watch the ghost vs. the real robot.

Tips: tags 1–4 m away work best. If the field looks off, open the alignment details: an orange tag
is one that doesn't match the layout (moved, or a different field version). Ignore it in Settings.

## How the alignment works

For every frame the detector returns tag corners. `estimate_tag_pose` gives the tag's pose in the
camera frame; if LiDAR depth at the tag center agrees within 20% it replaces the range. The pose is
moved into ARKit's world with the camera transform (`TagGeometry.worldPoseOfTag`).

`FieldAligner` keeps the last 30 s of sightings per tag, takes a robust average for each tag, then
solves for the field-to-world transform with a weighted 2D Procrustes fit on the tag centers plus
the tag face directions (so a single tag gives a full answer). Tags whose residual is far above
the median are dropped and the fit is redone. The app eases between fits so it never jumps.

The math lives in `Packages/GalaxiaKit` with unit tests, including a synthetic camera render that
checks detection, pose and frame conventions end to end.

## Project layout

```
GalaxiaXR/                 iOS app (SwiftUI + ARKit + RealityKit)
  App/AppModel.swift       state, NT data routing, recording, replay, demo
  AR/                      AR session, tag pipeline, RealityKit scene
  UI/                      HUD, settings, alignment details, sessions
Packages/GalaxiaKit/
  CAprilTag                AprilTag 3 C library (tag36h11 only) + a tiny C API
  AprilTagKit              Swift wrapper
  GalaxiaCore              NT4 client, MessagePack, WPILib struct decoding, field layouts,
                           alignment solver, error tracking, recordings
project.yml                XcodeGen spec
```

## Credits

- AprilTag 3 by the APRIL Robotics Laboratory, University of Michigan (BSD 2-Clause),
  see `Packages/GalaxiaKit/Sources/CAprilTag/LICENSE-apriltag.md`.
- 2026 REBUILT AprilTag layouts from WPILib (BSD 3-Clause).
- Inspired by the idea of AR robot visualization popularized in the FRC community. GalaxiaXR is an
  independent project with its own code.
