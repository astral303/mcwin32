/*
 * Tests for Windows shell child-process boundaries.
 *
 * Copyright (c) 2026
 *
 * This file is part of the Midnight Commander.
 *
 * The Midnight Commander is free software: you can redistribute it
 * and/or modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation, version 3 of the License.
 *
 * The Midnight Commander is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 */

#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0501
#endif

#define WIN32_LEAN_AND_MEAN
#include <Windows.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <unistd.h>
#include "win32_child.h"

typedef struct
{
    const char *name;
    const char *command;
} command_case_t;

static const command_case_t command_cases[] = {
    { "plain", "Write-Output plain" },
    { "spaces-and-quotes", "Get-Item -LiteralPath \"file name.mctest\"" },
    { "embedded-quotes", "Write-Output \"embedded \\\"quote\\\" value\"" },
    { "trailing-backslash", "C:\\path with spaces\\" }
};

static int
create_spaced_test_directory (char *directory, size_t directory_size)
{
    char temporary_directory[MAX_PATH];
    DWORD temporary_directory_length;
    int length;

    temporary_directory_length = GetTempPathA (sizeof (temporary_directory), temporary_directory);
    if (temporary_directory_length == 0 ||
        temporary_directory_length >= sizeof (temporary_directory))
    {
        fprintf (stderr, "Could not read the temporary directory.\n");
        return 0;
    }

    length = _snprintf (directory, directory_size, "%smcwin32 shell test %lu",
                        temporary_directory, (unsigned long) GetCurrentProcessId ());
    if (length < 0 || (size_t) length >= directory_size)
    {
        fprintf (stderr, "The test directory path is too long.\n");
        return 0;
    }

    if (!CreateDirectoryA (directory, NULL))
    {
        fprintf (stderr, "Could not create test directory <%s>: error %lu.\n", directory,
                 (unsigned long) GetLastError ());
        return 0;
    }

    return 1;
}

static int
resolve_executable_path (const char *path, char *absolute_path, size_t absolute_path_size)
{
    const DWORD length = SearchPathA (NULL, path, ".exe", (DWORD) absolute_path_size,
                                      absolute_path, NULL);

    if (length == 0 || length >= absolute_path_size)
    {
        fprintf (stderr, "Could not resolve probe executable <%s>.\n", path);
        return 0;
    }

    return 1;
}

static int
join_path (char *path, size_t path_size, const char *directory, const char *name)
{
    const int length = _snprintf (path, path_size, "%s\\%s", directory, name);

    if (length < 0 || (size_t) length >= path_size)
    {
        path[0] = '\0';
        fprintf (stderr, "Test path is too long for <%s>.\n", name);
        return 0;
    }

    return 1;
}

static int
remove_probe_result (const char *path)
{
    if (DeleteFileA (path) || GetLastError () == ERROR_FILE_NOT_FOUND)
        return 1;

    fprintf (stderr, "Could not remove stale probe result <%s>: error %lu.\n", path,
             (unsigned long) GetLastError ());
    return 0;
}

static int
set_expected_command (const char *command)
{
    if (SetEnvironmentVariableA ("MCWIN32_EXPECTED_COMMAND", command))
        return 1;

    fprintf (stderr, "Could not set the expected command: error %lu.\n",
             (unsigned long) GetLastError ());
    return 0;
}

static int
to_wide_string (const char *source, wchar_t *destination, size_t destination_size)
{
    const int length = MultiByteToWideChar (CP_ACP, 0, source, -1, destination,
                                             (int) destination_size);

    if (length != 0)
        return 1;

    fprintf (stderr, "Could not convert <%s> to a wide string: error %lu.\n", source,
             (unsigned long) GetLastError ());
    return 0;
}

static int
read_probe_result (const char *path)
{
    char result[8];
    FILE *result_file = fopen (path, "rb");

    if (result_file == NULL)
    {
        fprintf (stderr, "PowerShell argv probe did not create <%s>.\n", path);
        return 0;
    }
    if (fgets (result, sizeof (result), result_file) == NULL)
    {
        fprintf (stderr, "Could not read probe result <%s>.\n", path);
        fclose (result_file);
        return 0;
    }
    if (fclose (result_file) != 0)
    {
        fprintf (stderr, "Could not close probe result <%s>.\n", path);
        return 0;
    }
    if (strcmp (result, "PASS") != 0)
    {
        fprintf (stderr, "PowerShell argv probe reported <%s>.\n", result);
        return 0;
    }

    return 1;
}

static int
run_ansi_case (const char *probe_path, const char *result_path,
               const command_case_t *test_case)
{
    int shell_status;

    if (!set_expected_command (test_case->command) || !remove_probe_result (result_path))
        return 0;

    shell_status = w32_shellA (probe_path, test_case->command, NULL, NULL, NULL);
    if (shell_status != 0)
    {
        fprintf (stderr, "ANSI case <%s> failed with status %d.\n", test_case->name,
                 shell_status);
        return 0;
    }
    if (!read_probe_result (result_path))
    {
        fprintf (stderr, "ANSI case <%s> failed.\n", test_case->name);
        return 0;
    }

    printf ("ANSI case <%s> passed.\n", test_case->name);
    return 1;
}

static int
run_wide_case (const char *probe_path, const char *result_path,
               const command_case_t *test_case)
{
    wchar_t wide_probe_path[MAX_PATH];
    wchar_t wide_command[4096];
    int shell_status;

    if (!set_expected_command (test_case->command) || !remove_probe_result (result_path) ||
        !to_wide_string (probe_path, wide_probe_path,
                         sizeof (wide_probe_path) / sizeof (wide_probe_path[0])) ||
        !to_wide_string (test_case->command, wide_command,
                         sizeof (wide_command) / sizeof (wide_command[0])))
        return 0;

    shell_status = w32_shellW (wide_probe_path, wide_command, NULL, NULL, NULL);
    if (shell_status != 0)
    {
        fprintf (stderr, "wide case <%s> failed with status %d.\n", test_case->name,
                 shell_status);
        return 0;
    }
    if (!read_probe_result (result_path))
    {
        fprintf (stderr, "wide case <%s> failed.\n", test_case->name);
        return 0;
    }

    printf ("Wide case <%s> passed.\n", test_case->name);
    return 1;
}

int
main (int argc, char **argv)
{
    char original_directory[MAX_PATH];
    char test_directory[MAX_PATH];
    char result_path[MAX_PATH];
    char source_probe_path[MAX_PATH];
    char copied_probe_path[MAX_PATH];
    DWORD original_directory_length;
    int status = EXIT_FAILURE;
    size_t index;

    if (argc != 2)
    {
        fprintf (stderr, "Usage: w32_shell_test.exe <pwsh-probe.exe>\n");
        return EXIT_FAILURE;
    }

    original_directory_length = GetCurrentDirectoryA (sizeof (original_directory),
                                                       original_directory);
    if (original_directory_length == 0 || original_directory_length >= sizeof (original_directory))
    {
        fprintf (stderr, "Could not read the original working directory.\n");
        return EXIT_FAILURE;
    }
    if (!resolve_executable_path (argv[1], source_probe_path, sizeof (source_probe_path)) ||
        !create_spaced_test_directory (test_directory, sizeof (test_directory)))
        return EXIT_FAILURE;

    result_path[0] = '\0';
    copied_probe_path[0] = '\0';
    if (!join_path (result_path, sizeof (result_path), test_directory, "probe-result.txt") ||
        !join_path (copied_probe_path, sizeof (copied_probe_path), test_directory,
                    "pwsh.exe"))
        goto cleanup;
    if (!CopyFileA (source_probe_path, copied_probe_path, TRUE))
    {
        fprintf (stderr, "Could not copy probe from <%s> to <%s>: error %lu.\n",
                 source_probe_path, copied_probe_path, (unsigned long) GetLastError ());
        goto cleanup;
    }

    if (!SetEnvironmentVariableA ("MCWIN32_EXPECTED_DIRECTORY", test_directory) ||
        !SetEnvironmentVariableA ("MCWIN32_PROBE_RESULT", result_path))
    {
        fprintf (stderr, "Could not set the probe environment: error %lu.\n",
                 (unsigned long) GetLastError ());
        goto cleanup;
    }
    if (!SetCurrentDirectoryA (test_directory))
    {
        fprintf (stderr, "Could not enter test directory <%s>: error %lu.\n", test_directory,
                 (unsigned long) GetLastError ());
        goto cleanup;
    }

    for (index = 0; index < sizeof (command_cases) / sizeof (command_cases[0]); ++index)
    {
        if (!run_ansi_case (copied_probe_path, result_path, &command_cases[index]) ||
            !run_wide_case (copied_probe_path, result_path, &command_cases[index]))
            goto cleanup;
    }

    status = EXIT_SUCCESS;

cleanup:
    if (!SetCurrentDirectoryA (original_directory))
    {
        fprintf (stderr, "Could not restore working directory <%s>: error %lu.\n",
                 original_directory, (unsigned long) GetLastError ());
        status = EXIT_FAILURE;
    }
    if (result_path[0] != '\0' && !DeleteFileA (result_path) &&
        GetLastError () != ERROR_FILE_NOT_FOUND)
    {
        fprintf (stderr, "Could not remove probe result <%s>: error %lu.\n", result_path,
                 (unsigned long) GetLastError ());
        status = EXIT_FAILURE;
    }
    if (copied_probe_path[0] != '\0' && !DeleteFileA (copied_probe_path) &&
        GetLastError () != ERROR_FILE_NOT_FOUND)
    {
        fprintf (stderr, "Could not remove copied probe <%s>: error %lu.\n", copied_probe_path,
                 (unsigned long) GetLastError ());
        status = EXIT_FAILURE;
    }
    if (!RemoveDirectoryA (test_directory))
    {
        fprintf (stderr, "Could not remove test directory <%s>: error %lu.\n", test_directory,
                 (unsigned long) GetLastError ());
        status = EXIT_FAILURE;
    }

    if (status == EXIT_SUCCESS)
        printf ("Windows PowerShell ANSI/wide argv and CWD regression tests passed.\n");

    return status;
}
