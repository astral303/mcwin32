# Interactive Windows Terminal tests

This opt-in suite drives a real mcwin32 process inside Windows Terminal. It is intended for UI, console-input, viewer, shell, and repaint regressions that cannot be proved by a redirected-process test.

The suite is not part of the ordinary noninteractive build. It requires an unlocked interactive Windows desktop and runs one scenario at a time under a named lock.

This is a modern developer-host harness, not a Windows XP test runner. Windows Terminal and PowerShell 7 do not run on XP. Keep portable behavioral coverage in native C/C++ tests; use this suite to verify the same behavior in a real current terminal. End-to-end XP coverage requires a separate legacy-console harness in an XP environment.

## Prerequisites

- Windows Terminal (`wt.exe`) and PowerShell 7 (`pwsh.exe`) must be available on `PATH`.
- Build the requested mcwin32 configuration before running the suite. Local mise workflows use `build-debug` and `build-release` for x86, with `build-debug-x64` and `build-release-x64` as the x64 variants.
- Keep the desktop session unlocked for the entire run. The test window may be visible, but the input helper does not depend on foreground focus.
- Do not run two desktop suites concurrently. The runner rejects a second run instead of allowing console attachment to cross between scenarios.

The runner sets `MC_PROFILE_ROOT` to a scenario-owned directory. It does not read or modify the normal Midnight Commander profile.

## Coverage

The suite contains independent scenario packs. The default run omits packs and cells marked opt-in:

| Pack | Coverage |
| --- | --- |
| `harness.*` | Launch/capture/exit, console input, marker synchronization, and sequential cleanup |
| `console.*` | Ctrl+O user-screen restoration, retained shell output, and console geometry |
| `archive.*` | ZIP extfs entry/exit navigation and clean missing-interpreter errors |
| `viewer.*` | Raw and extension-filtered F3 over all four plain/spaced directory and filename combinations |
| `shell.*` | Ctrl+Enter filenames, Ctrl+Shift+Enter full paths, Alt+A current directories, and manually entered path controls |
| `shell-interrupt.*` | Ctrl+C delivery to a foreground native process while MC remains alive |
| `directory-move.*` | Shift+F6 renames of nonempty directories with spaces, including a source held open by another process |
| `pandoc.*` | Opt-in reproduction using a quoted HTML command and a controlled external-viewer rule |
| Additional PowerShell cells | Unicode plus spaces, shell metacharacters, apostrophes, and literal percent signs |

Explicit `cmd.exe` and unset-`SHELL` controls are disabled by default because they require matching `-ShellMode` values. A filtered Unicode viewer diagnostic is also opt-in for the known BusyBox script-encoding boundary described below.

The Ctrl+Enter, Ctrl+Shift+Enter, and Alt+A cells record the draft terminal text and the exact PowerShell source submitted by MC. They compare safe bare tokens and whole single-quoted tokens before using `Test-Path -LiteralPath` to prove that PowerShell resolves the intended file or directory. This keeps presentation and execution regressions independently visible in the retained artifacts.

## Run scenarios directly

Run these commands from the repository root:

```powershell
# List every scenario and tag, including disabled diagnostic probes.
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 -List

# Run the default debug smoke scenarios.
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1

# Run one named scenario and retain all of its artifacts.
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name harness.launch-capture-exit `
    -KeepArtifacts

# Run all smoke-tagged scenarios against the release build.
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Tag smoke `
    -BuildType Release

# Run more than one named pattern.
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name 'viewer.raw.*,shell.ctrl-enter.*'
```

`-Name` accepts wildcard patterns and comma-separated pattern lists. An explicit name can select a scenario that is disabled by default. `-Tag` accepts comma-separated tags and selects scenarios having any requested tag. The process exits nonzero when any selected scenario fails.

`-BuildType` selects `bin.vs170\debug\mc.exe` or `bin.vs170\release\mc.exe`. Use `-McPath` to test another exact build artifact, including an x64 build under `bin.vs170\x64`. `-TimeoutSeconds` controls every bounded wait, `-ArtifactRoot` changes the run-output root, and `-KeepArtifacts` retains passing scenario directories. Use longer timeouts only for operations that are genuinely slow.

The filtered Unicode viewer scenario is an opt-in known-failure diagnostic:

```powershell
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name viewer.filtered.unicode-spaced-dir.unicode-spaced-file
```

It records a pre-existing boundary where non-ASCII filename bytes from a generated extension script do not round-trip through the bundled BusyBox shell. Raw F3 and PowerShell Unicode scenarios remain enabled controls. Keeping the failing cell selectable makes a later encoding fix reproducible without making the ordinary space-path suite fail for an unrelated defect.

The original HTML/pandoc reproduction is also opt-in, so pandoc remains a manual validation tool instead of a test dependency:

```powershell
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name pandoc.html.spaced-dir.spaced-file `
    -BuildType Release
```

It verifies a `pandoc "input file.html"` conversion from MC's PowerShell command line and normal F3 through a controlled pandoc extension rule. The run produces the same JSON and JUnit reports as the dependency-free scenarios.

This opt-in scenario additionally requires `pandoc.exe` on `PATH`.

The directory-move pack includes a default locked-directory regression and an opt-in successful-rename control:

```powershell
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name directory-move.locked.spaced-name

pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name directory-move.rename.spaced-name
```

The locked scenario starts a test-owned hidden PowerShell process with the source as its current directory. It verifies that Shift+F6 reports the directory as in use, leaves the source intact, and does not create the target. The scenario owns and stops the lock process; it does not depend on Python or an existing server.

The archive pack creates its own ZIP fixtures. `archive.enter.zip` checks basic extfs entry. `archive.exit.returns-to-host-directory` enters short and long archive names, selects `..`, and verifies that both return to the exact host directory. These scenarios require `perl.exe` on `PATH`; the local mise task supplies the project-local Strawberry Perl installation. `archive.missing-perl.clean-error` removes Perl from the launched MC process and verifies that the resulting pipe error does not emit a GLib assertion.

The optional ignored `mise.local.toml` may expose equivalent shortcuts:

```powershell
mise run terminal-test -- -Name harness.launch-capture-exit
mise run terminal-check
mise run terminal-test-x64 -- -Name harness.launch-capture-exit
mise run terminal-test-x64 -- -Name shell.ctrl-shift-enter.spaced-dir.spaced-file
mise run terminal-test-x64 -- -Name shell.alt-a.spaced-dir
mise run terminal-test-x64 -- -Name shell-interrupt.ctrl-c.foreground-process
mise run terminal-test-x64 -- -Name 'archive.*'
mise run terminal-test-x64 -- -Name console.ctrl-o.latest-output-visible -KeepArtifacts
mise run terminal-check-x64
```

`terminal-check` rebuilds the x86 release configuration, runs the noninteractive release checks, executes the default desktop matrix, and finishes with the explicit cmd and unset-`SHELL` controls. `terminal-check-x64` performs the same workflow against `bin.vs170\x64\release\mc.exe`.

Local mise configuration is a developer convenience and must not be included in a pull request.

## Run native regression tests

The native regression suite does not need Windows Terminal or an interactive desktop. From an x86 Visual Studio developer shell, after configuring `mcwin32`, run:

```powershell
Set-Location .\mcwin32
& .\support\gmake-42.exe "SHELL=$env:ComSpec" debug test
& .\support\gmake-42.exe "SHELL=$env:ComSpec" release test
```

The shell test copies an argv probe into a path containing spaces, launches it through the ANSI and wide PowerShell paths, and verifies the child argv and CWD. It covers spaces, embedded quotes, and trailing backslashes at the real `CreateProcess` boundary. The rename test holds a nonempty directory with spaces as the process CWD and verifies that both ANSI and wide rename calls report `EBUSY` for the resulting sharing violation.

An ignored `mise.local.toml` can expose the equivalent shortcuts:

```powershell
mise run test-native-debug
mise run test-native-release
mise run test-native-debug-x64
mise run test-native-release-x64
```

The local x86 and x64 task families use `vcvars32.bat` with `vc2022` and `vcvars64.bat` with `vc2022-x64`, respectively. Their binary and object directories coexist. Switching families automatically regenerates the shared Makefiles for the requested architecture.

The native sources retain the project's Windows XP API target. Passing them on a current developer machine verifies portable behavior, but it does not replace an end-to-end import and runtime check on XP.

## Select the shell backend

The runner sets `SHELL` only in the launched MC process:

- `ProfilePowerShell` is the default. It uses the absolute path of the PowerShell process running the test, matching the `mc` function in the developer PowerShell profile.
- `Unset` removes `SHELL` so the scenario can characterize mcwin32's default backend.
- `Cmd` sets `SHELL` to the resolved `ComSpec` path.

Use `-ShellPath` with `ProfilePowerShell` or `Cmd` to test an exact executable:

```powershell
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name harness.input-and-marker `
    -ShellMode ProfilePowerShell `
    -ShellPath 'C:\Program Files\PowerShell\7\pwsh.exe'
```

Each launch writes the requested shell mode, exact `SHELL` value, PowerShell host path, MC path, profile root, and working directory to its `session-*/launch-environment.json` file.

Run the opt-in backend controls with their required modes:

```powershell
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name shell.cmd.quoted-relative-spaced-file `
    -ShellMode Cmd

pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name shell.unset.default-cmd `
    -ShellMode Unset
```

The unset control proves that mcwin32 selects the inherited `ComSpec` backend. The cmd control verifies that quoted filenames still use cmd's `/C` behavior.

## Artifacts and failures

Each run creates a uniquely named directory under `%TEMP%\mcwin32-terminal-tests` unless `-ArtifactRoot` overrides it. `results.json` and `junit.xml` always remain at the run root. The JSON file preserves the complete scenario data. The JUnit-compatible XML uses the common `testsuites`/`testsuite`/`testcase` structure for CI dashboards and historical visualization. It records suite configuration, case parameters, timings, failures, and retained artifact directories using both an `attachment` property and `[[ATTACHMENT|path]]` output.

Point any JUnit-compatible report publisher at the run's `junit.xml` file; no conversion step is required.

Passing scenario directories are removed by default. `-KeepArtifacts` retains them. Failed scenarios are always retained and include:

- `context.json` with runner and build selection;
- a `session-*` directory per launch, containing the exact child environment, process markers, input actions, and captures;
- `events.jsonl` with timestamped lifecycle, input, and capture events;
- named terminal captures and serialized input actions;
- `failure.txt`, launcher errors, and the MC exit code when available;
- the isolated fixture and profile trees.

Terminal text captures use one of two UI Automation ranges:

- `Document` contains the terminal's exposed screen and scrollback.
- `Visible` contains only the rows currently visible in the terminal viewport.

The `console.ctrl-o.latest-output-visible` scenario records both ranges before and after a controlled two-line PowerShell command. It also writes `*-console-state.json` files at each transition. Those files contain the console buffer size, viewport rectangle, cursor position, and attributes reported by `GetConsoleScreenBufferInfo`. Together, the text and geometry artifacts distinguish lost output from scrollback, viewport, and MC repaint problems.

The `console.launch.oldest-line-reachable` scenario pauses with a full pre-launch viewport, then verifies that rows displaced by the Ctrl+O command line and keybar remain in Windows Terminal scrollback. It also checks that those rows occur exactly once after MC exits.

Run the disabled failure probe to verify nonzero exit handling and artifact retention:

```powershell
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name harness.intentional-failure
```

That command is expected to fail. It is never included in an unfiltered run.

## Add a scenario

Add a `.ps1` file under `scenarios` that returns one or more scenario objects. Keep transport and lifecycle behavior in `framework`; scenario files should contain only fixture setup, actions, synchronization, and assertions.

```powershell
[pscustomobject] @{
    Name = 'viewer.example'
    Tags = @('viewer')
    DisabledByDefault = $false
    Run = {
        param($Context)

        $session = Start-McTerminalSession -Context $Context
        try {
            $text = Wait-McTerminalSessionText `
                -Session $session `
                -Needle 'expected.txt' `
                -Timeout $Context.Timeout
            Assert-McTextContains -Actual $text -Expected 'expected.txt'
        }
        finally {
            Stop-McTerminalSession -Session $session
        }
    }
}
```

Use these scenario rules:

1. Create files only inside `$Context.FixtureRoot`, `$Context.ProfileRoot`, or `$Context.ArtifactDirectory`.
2. Wait for terminal text, marker files, or process state. Do not use fixed sleeps as the primary synchronization mechanism.
3. Inject input through `Send-McTerminalText` and `Send-McTerminalKey`; do not use `SendKeys` or foreground-window assumptions.
4. Put the expected behavior in an assertion with a concrete failure message.
5. Stop every session in `finally`; the runner performs a second cleanup pass for interrupted scenarios.

Pass `-PrelaunchLines` to `Start-McTerminalSession` when a scenario needs deterministic pre-existing output or scrollback. Add `-CaptureConsoleState`, then call `Save-McConsoleState` at meaningful transitions when the failure could involve the console buffer, viewport, or cursor. Geometry capture is diagnostic and opt-in because each sample starts a helper process.

Use `-PauseBeforeMcLaunch` when a scenario must inspect the exact boundary between seeded output and MC startup. `Start-McTerminalSession` then returns after the launcher flushes its pre-launch lines. Capture or assert that state, then call `Resume-McTerminalSession` to start MC. Keep the session in a `try`/`finally` block so an assertion failure also closes a paused launcher.

## Troubleshooting

`Windows Terminal did not expose a TermControl` means the runner found the window but could not find its terminal automation element. Confirm the desktop is interactive and that the window was not moved into an existing tab.

`TermControl does not expose TextPattern` means the installed Windows Terminal cannot provide terminal text through UI Automation. The capture boundary is isolated in `framework/Capture.psm1` so a console-buffer backend can be added without changing scenarios.

UI Automation is the current capture backend because the feasibility smoke test exposes full-screen MC content through `TermControl/TextPattern` on supported Windows Terminal versions. Ordinary text and key input is independent of that backend and uses console attachment plus `WriteConsoleInputW`.

The foreground-interruption scenario uses `GenerateConsoleCtrlEvent` after attaching its input helper to the test console. This emits a real `CTRL_C_EVENT` to the console processes instead of inserting a Ctrl+C key record.

The control event also reaches the PowerShell process that launched MC, so its `$LASTEXITCODE` can become `1` even after MC accepts F10. The scenario retains the actual `mc.exe` process handle and verifies that MC terminates; it does not treat the launcher's post-interrupt `$LASTEXITCODE` as MC's exit code.

An input attachment failure usually means the launcher exited before input arrived or another process attached to its console. Inspect `console-process-id.txt`, `launcher-error.txt`, and `events.jsonl`, then confirm no other desktop suite is running.

A timeout should be diagnosed from the last named terminal capture and marker files. Increase `-TimeoutSeconds` only when the operation is genuinely slower; do not mask a missing state transition with a longer delay.
