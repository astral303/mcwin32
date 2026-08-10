/*
 * PowerShell argv probe for Windows child-process regression tests.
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

static int
read_required_environment (const char *name, char *value, DWORD value_size)
{
    const DWORD length = GetEnvironmentVariableA (name, value, value_size);

    if (length == 0 || length >= value_size)
    {
        fprintf (stderr, "Could not read required environment variable %s.\n", name);
        return 0;
    }

    return 1;
}

int
main (int argc, char **argv)
{
    char expected_command[4096];
    char expected_directory[MAX_PATH];
    char result_path[MAX_PATH];
    char actual_directory[MAX_PATH];
    DWORD actual_directory_length;
    FILE *result_file;
    int failed = 0;
    int index;

    if (!read_required_environment ("MCWIN32_EXPECTED_COMMAND", expected_command,
                                    sizeof (expected_command)) ||
        !read_required_environment ("MCWIN32_EXPECTED_DIRECTORY", expected_directory,
                                    sizeof (expected_directory)) ||
        !read_required_environment ("MCWIN32_PROBE_RESULT", result_path, sizeof (result_path)))
        return EXIT_FAILURE;

    if (argc != 3)
    {
        fprintf (stderr, "Expected 3 argv entries, received %d.\n", argc);
        failed = 1;
    }

    for (index = 0; index < argc; index++)
        fprintf (stderr, "argv[%d]=<%s>\n", index, argv[index]);

    if (argc > 1 && strcmp (argv[1], "-c") != 0)
    {
        fprintf (stderr, "Expected argv[1] to be <-c>.\n");
        failed = 1;
    }
    if (argc > 2 && strcmp (argv[2], expected_command) != 0)
    {
        fprintf (stderr, "Expected command <%s>, received <%s>.\n", expected_command, argv[2]);
        failed = 1;
    }

    actual_directory_length = GetCurrentDirectoryA (sizeof (actual_directory), actual_directory);
    if (actual_directory_length == 0 || actual_directory_length >= sizeof (actual_directory))
    {
        fprintf (stderr, "Could not read the child working directory.\n");
        failed = 1;
    }
    else if (_stricmp (actual_directory, expected_directory) != 0)
    {
        fprintf (stderr, "Expected CWD <%s>, received <%s>.\n", expected_directory,
                 actual_directory);
        failed = 1;
    }

    result_file = fopen (result_path, "wb");
    if (result_file == NULL)
    {
        fprintf (stderr, "Could not create probe result <%s>.\n", result_path);
        return EXIT_FAILURE;
    }
    fputs (failed ? "FAIL" : "PASS", result_file);
    if (fclose (result_file) != 0)
    {
        fprintf (stderr, "Could not close probe result <%s>.\n", result_path);
        return EXIT_FAILURE;
    }

    return failed ? EXIT_FAILURE : EXIT_SUCCESS;
}
