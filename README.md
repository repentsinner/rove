# Rove

Rove is a control interface for [grblHAL](https://github.com/grblHAL) and
[LinuxCNC](https://linuxcnc.org) machines, built to respond at the speed
of the display in both directions. Hold a jog button and the command goes
to the controller at once. Rove asks for the machine's state 125 times a
second and is designed to draw 60 to 120 frames a second, so the screen
keeps up with the machine while it moves. It runs on a desktop computer
and connects to the controller over the network.

Rove is in early development and isn't ready for production machines.

## Safety

Rove is not a safety system. It doesn't detect collisions, and its stop
controls travel over the network, so they can't replace a hardware
emergency stop. It checks programs and jogs against the travel limits
the controller reports, but those checks can miss a move that damages the
machine, the tool, or the work.

Test Rove against a simulator, or on a development machine with no
workpiece mounted and the spindle off. Keep a hardware emergency stop
within reach.

## Features

- **Jogging without a hold delay.** Some control software waits a quarter
  of a second or more to tell a held jog button from a tap, and only then
  starts the machine. Rove sends a continuous jog the moment the button
  goes down and cancels it the moment the button comes up. It doesn't
  wait for a timer or for the next frame.
- **Display-rate feedback.** Most control software asks the controller
  for its position 4 to 10 times a second, so the readout and the tool
  move in visible steps. Rove asks 125 times a second. It aims to hold the
  display's full frame rate while a program runs and the operator orbits
  a toolpath of 120,000 segments.
- **An interface that stays when the controller changes.** Moving a
  machine from grblHAL to LinuxCNC usually means learning a new interface
  as well as a new controller. Rove detects which one it's connected to
  and shows the same screens and controls for both, so what an operator
  learned on grblHAL carries over.
- **A toolpath that shows what the machine will do.** Color shows the
  feed rate, and opacity shows the spindle speed. During a run, finished
  moves dim and the moves coming up in the next moments glow.

Rove also covers much of what any sender does: homing, jogging, work
offsets, a G-code console, starting and pausing programs, feed and spindle
overrides, manual tool changes, travel-limit checks, and alarm recovery.
It doesn't yet have probing, tool-length measurement, single-block
stepping, resuming from a line, macros, or handheld pendant support.
[ROADMAP.md](ROADMAP.md) lists the work ahead.

## Controllers

The two controllers divide the work differently, and Rove connects to
each in its own way:

- **grblHAL** receives a program line by line. Rove connects to the
  controller over WebSocket and streams the program into its buffer.
- **LinuxCNC** runs a program from its own disk. Rove connects to
  [`linuxcnc-ws`](bridge/linuxcnc_ws/README.md), a small server from this
  repository that runs on the LinuxCNC host. Install it there before
  connecting.

## Getting started

Rove builds from source on macOS, Windows, and Linux.

1. Install the compiler for the platform:

   - **macOS:** Xcode.
   - **Windows:** Visual Studio Build Tools 2022 with the "Desktop
     development with C++" workload. Run the commands that follow in Git
     Bash.
   - **Ubuntu:** these packages, or their equivalents on another
     distribution:

     ```sh
     sudo apt-get install clang cmake ninja-build pkg-config \
       libgtk-3-dev liblzma-dev libstdc++-12-dev libc++-dev \
       libc++abi-dev libgl-dev libegl-dev libgles-dev libdrm-dev \
       libgbm-dev zlib1g-dev libudev-dev
     ```

2. Clone the repository and install the toolchain:

   ```sh
   git clone https://github.com/repentsinner/rove.git
   cd rove
   ./tools/setup-toolchain.sh
   ```

   The script installs the build tools into `toolchain/`. It also
   installs the Flutter version manager `fvm` and the Python tool `uv`
   under `~/.local`, where other projects can share them.

3. Fetch the dependencies, then build and start Rove:

   ```sh
   ./tools/build.sh setup
   ./tools/build.sh run
   ```

`./tools/build.sh help` lists the other commands. To put the toolchain on
the shell's `PATH`, source `tools/activate-env.sh`, or
`tools/activate-env.fish` in fish.

To rebuild the toolchain from scratch, run
`./tools/setup-toolchain.sh clean`, then `./tools/setup-toolchain.sh`.
The `clean` command also deletes the Flutter versions that `fvm` holds for
other projects, which `fvm` then has to download again.

## Usage

The icons on the left edge of the window open the sidebars, in the order
an operator works through a job:

1. In **Session Initialization**, create a profile with the controller's
   WebSocket address, then select **Connect**. A grblHAL controller
   usually listens at `ws://<ip-address>:80`, and the LinuxCNC bridge at
   `ws://<ip-address>:5710`. Rove detects which controller answers.
2. In the same sidebar, select **Home Machine**.
3. In **Workpiece Setup**, jog to the origin of the work and set the
   work zero there.
4. In **Job Explorer**, select a program. For grblHAL, Rove lists a folder on
   the computer it runs on. For LinuxCNC, it lists the programs on the
   LinuxCNC host.
5. In **Run Job**, check that validation passed, then select **Start**.
   The same sidebar pauses and stops the job and adjusts its rates.

## Architecture

Rove is a Flutter application in a Dart workspace. The machine model at
its center doesn't depend on a controller. Each controller has a backend
package that translates its protocol into that model, so the interface
reads the same state whichever controller is connected.

The root `lib/` holds the application shell and its dependency injection.
The rest lives under `packages/`:

| Package | Role |
|---|---|
| `cnc_machine_domain` | Machine model, services, and repository interfaces |
| `rove_domain` | The machine model plus Rove's own domain services |
| `rove_application` | Application state and use cases |
| `rove_presentation` | View models that shape application state for the interface |
| `rove_ui` | Widgets, layouts, and theming |
| `rove_infrastructure` | Network transport and repository implementations |
| `rove_backend_grblhal`, `rove_backend_linuxcnc` | One backend per controller |
| `grblhal_protocol`, `linuxcnc_protocol` | Wire protocol parsing and messages |
| `gcode_core` | G-code parsing and path representation |
| `rove_rendering` | The 3D scene and its theme |
| `cnc_scene_description`, `tech_vis_renderer`, `tech_vis_thermion` | Scene description and the renderer that draws it |
| `camera_rig` | Orbit camera |
| `tool_geometry` | Meshes for cutting tools |

This repository holds the open edition. A pro edition can extend it.

## Contributing

[SPEC.md](SPEC.md) gives the design and its rationale, and
[REQUIREMENTS.md](REQUIREMENTS.md) gives the problems it answers.

Run `./tools/build.sh ci` before pushing. It runs most of the checks
that GitHub Actions runs. Then open a pull request. Commit messages follow
[Conventional Commits](https://www.conventionalcommits.org/), because the
release automation derives versions and `CHANGELOG.md` from them.

Frame timing needs a GPU, so CI doesn't measure it. To measure it, close
other GPU-heavy apps and run `tools/frame-timing.sh`. The script drives
the app in profile mode through a simulated run of a 120,000-segment
reference program while orbiting the 3D view. It repeats that five times
and prints the median 90th- and 99th-percentile frame build, raster, and
GPU times.

## License

Rove is under the [BSD 3-Clause license](LICENSE), with two exceptions:

- The LinuxCNC bridge in `bridge/linuxcnc_ws` is under
  [GPL-3.0-or-later](bridge/linuxcnc_ws/LICENSE). It runs on the LinuxCNC
  machine as its own process.
- Some bundled models, lighting, and fonts come from other authors.
  [Asset attribution](assets/ATTRIBUTION.md) lists each one with its
  license.
