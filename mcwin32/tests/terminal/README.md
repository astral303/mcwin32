# Interactive Windows Terminal tests

This opt-in suite drives a real mcwin32 process inside Windows Terminal. It is intended for UI, console-input, viewer, shell, and repaint regressions that cannot be proved by a redirected-process test.

The suite is not part of the ordinary noninteractive build. It requires an unlocked interactive Windows desktop and runs one scenario at a time under a named lock.

This is a modern developer-host harness, not a Windows XP test runner. Windows Terminal and PowerShell 7 do not run on XP. Keep portable behavioral coverage in native C/C++ tests; use this suite to verify the same behavior in a real current terminal. End-to-end XP coverage requires a separate legacy-console harness in an XP environment.

## Prerequisites

- Windows Terminal (`wt.exe`) and PowerShell 7 (`pwsh.exe`) must be available on `PATH`.
- Build the requested mcwin32 configuration before running the suite. From the repository root, use `mise run build-debug` or `mise run build-release` when local mise tasks are configured.
- Keep the desktop session unlocked for the entire run. The test window may be visible, but the input helper does not depend on foreground focus.
- Do not run two desktop suites concurrently. The runner rejects a second run instead of allowing console attachment to cross between scenarios.

The runner sets `MC_PROFILE_ROOT` to a scenario-owned directory. It does not read or modify the normal Midnight Commander profile.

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
```

`-Name` accepts wildcard patterns and comma-separated pattern lists. `-Tag` accepts comma-separated tags and selects scenarios having any requested tag. The process exits nonzero when any selected scenario fails.

The filtered Unicode viewer scenario is an opt-in known-failure diagnostic:

```powershell
pwsh -NoProfile -File .\mcwin32\tests\terminal\run.ps1 `
    -Name viewer.filtered.unicode-spaced-dir.unicode-spaced-file
```

It records a pre-existing boundary where non-ASCII filename bytes from a generated extension script do not round-trip through the bundled BusyBox shell. Raw F3 and PowerShell Unicode scenarios remain enabled controls. Keeping the failing cell selectable makes a later encoding fix reproducible without making the ordinary space-path suite fail for an unrelated defect.

The optional ignored `mise.local.toml` may expose equivalent shortcuts:

```powershell
mise run terminal-test -- -Name harness.launch-capture-exit
mise run terminal-check
```

Local mise configuration is a developer convenience and must not be included in a pull request.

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

## Artifacts and failures

Each run creates a uniquely named directory under `%TEMP%\mcwin32-terminal-tests` unless `-ArtifactRoot` overrides it. `results.json` and `junit.xml` always remain at the run root. The JSON file preserves the complete scenario data. The JUnit-compatible XML uses the common `testsuites`/`testsuite`/`testcase` structure for CI visualization and exposes retained artifact directories as attachment properties.

Passing scenario directories are removed by default. `-KeepArtifacts` retains them. Failed scenarios are always retained and include:

- `context.json` with runner and build selection;
- a `session-*` directory per launch, containing the exact child environment, process markers, input actions, and captures;
- `events.jsonl` with timestamped lifecycle, input, and capture events;
- named terminal captures and serialized input actions;
- `failure.txt`, launcher errors, and the MC exit code when available;
- the isolated fixture and profile trees.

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

## Troubleshooting

`Windows Terminal did not expose a TermControl` means the runner found the window but could not find its terminal automation element. Confirm the desktop is interactive and that the window was not moved into an existing tab.

`TermControl does not expose TextPattern` means the installed Windows Terminal cannot provide terminal text through UI Automation. The capture boundary is isolated in `framework/Capture.psm1` so a console-buffer backend can be added without changing scenarios.

An input attachment failure usually means the launcher exited before input arrived or another process attached to its console. Inspect `console-process-id.txt`, `launcher-error.txt`, and `events.jsonl`, then confirm no other desktop suite is running.

A timeout should be diagnosed from the last named terminal capture and marker files. Increase `-TimeoutSeconds` only when the operation is genuinely slower; do not mask a missing state transition with a longer delay.
