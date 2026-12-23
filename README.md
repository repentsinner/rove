# Rove

Rove is an operator interface for CNC machines: the screen an operator
uses to load a program, set up the machine, and run the job. It runs on a
desktop computer and connects over the network to the machine's
controller, the computer or board that drives the motors. Rove works with
two controllers, [grblHAL](https://github.com/grblHAL) and
[LinuxCNC](https://linuxcnc.org), and shows the same interface for both.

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

- **3D view.** Rove draws the program's toolpath, the machine's work
  envelope, and the tool at its reported position.
- **Manual control.** The operator homes the machine, jogs it by fixed
  steps or continuously, switches the spindle and coolant, and sets work
  zero.
- **Program runs.** The operator starts, pauses, resumes, and stops a
  program, and adjusts feed, rapid, and spindle rates while it runs. Rove
  highlights the line the controller reports.
- **Tool changes.** A program that pauses for a manual tool change shows
  a task that the operator completes to continue.
- **Checks before a run.** Rove compares the program with the work
  envelope and marks the moves that leave it.
- **Alarms.** Rove shows the errors the controller reports, and guides
  the operator through clearing a grblHAL alarm.
- **Console.** The operator sends G-code by hand and reads the
  controller's replies.

[ROADMAP.md](ROADMAP.md) lists the work ahead, including tool-length
probing and support for handheld pendants.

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
