/*
 * Tests for Windows rename error reporting.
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

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

#include <unistd.h>

typedef struct
{
    char original_directory[MAX_PATH];
    char root_directory[MAX_PATH];
    char source_directory[MAX_PATH];
    char target_directory[MAX_PATH];
    char source_file[MAX_PATH];
    char target_file[MAX_PATH];
} rename_fixture_t;

static int
join_path (char *path, size_t path_size, const char *directory, const char *name)
{
    const int length = _snprintf (path, path_size, "%s\\%s", directory, name);

    if (length >= 0 && (size_t) length < path_size)
        return 1;

    path[0] = '\0';
    fprintf (stderr, "Test path is too long for <%s>.\n", name);
    return 0;
}

static int
remove_file_if_present (const char *path)
{
    DWORD system_error;

    if (path[0] == '\0' || DeleteFileA (path))
        return 1;

    system_error = GetLastError ();
    if (system_error == ERROR_FILE_NOT_FOUND || system_error == ERROR_PATH_NOT_FOUND)
        return 1;

    fprintf (stderr, "Could not remove test file <%s>: error %lu.\n", path,
             (unsigned long) system_error);
    return 0;
}

static int
remove_directory_if_present (const char *path)
{
    DWORD system_error;

    if (path[0] == '\0' || RemoveDirectoryA (path))
        return 1;

    system_error = GetLastError ();
    if (system_error == ERROR_FILE_NOT_FOUND || system_error == ERROR_PATH_NOT_FOUND)
        return 1;

    fprintf (stderr, "Could not remove test directory <%s>: error %lu.\n", path,
             (unsigned long) system_error);
    return 0;
}

static int
cleanup_fixture (const rename_fixture_t *fixture)
{
    int success = 1;

    if (fixture->original_directory[0] != '\0' &&
        !SetCurrentDirectoryA (fixture->original_directory))
    {
        fprintf (stderr, "Could not restore working directory <%s>: error %lu.\n",
                 fixture->original_directory, (unsigned long) GetLastError ());
        success = 0;
    }

    if (!remove_file_if_present (fixture->source_file))
        success = 0;
    if (!remove_file_if_present (fixture->target_file))
        success = 0;
    if (!remove_directory_if_present (fixture->source_directory))
        success = 0;
    if (!remove_directory_if_present (fixture->target_directory))
        success = 0;
    if (!remove_directory_if_present (fixture->root_directory))
        success = 0;

    return success;
}

static int
prepare_fixture (rename_fixture_t *fixture, const char *case_name)
{
    char temporary_directory[MAX_PATH];
    DWORD path_length;
    HANDLE file;
    int length;

    ZeroMemory (fixture, sizeof (*fixture));

    path_length = GetCurrentDirectoryA (sizeof (fixture->original_directory),
                                        fixture->original_directory);
    if (path_length == 0 || path_length >= sizeof (fixture->original_directory))
    {
        fprintf (stderr, "Could not read the original working directory.\n");
        return 0;
    }

    path_length = GetTempPathA (sizeof (temporary_directory), temporary_directory);
    if (path_length == 0 || path_length >= sizeof (temporary_directory))
    {
        fprintf (stderr, "Could not read the temporary directory.\n");
        return 0;
    }

    length = _snprintf (fixture->root_directory, sizeof (fixture->root_directory),
                        "%smcwin32 rename test %lu %s", temporary_directory,
                        (unsigned long) GetCurrentProcessId (), case_name);
    if (length < 0 || (size_t) length >= sizeof (fixture->root_directory) ||
        !join_path (fixture->source_directory, sizeof (fixture->source_directory),
                    fixture->root_directory, "2017 Service Manual HTML") ||
        !join_path (fixture->target_directory, sizeof (fixture->target_directory),
                    fixture->root_directory, "Forester 2017 Service Manual HTML") ||
        !join_path (fixture->source_file, sizeof (fixture->source_file),
                    fixture->source_directory, "nested-file.txt") ||
        !join_path (fixture->target_file, sizeof (fixture->target_file),
                    fixture->target_directory, "nested-file.txt"))
    {
        fprintf (stderr, "Could not construct the rename fixture paths.\n");
        return 0;
    }

    if (!CreateDirectoryA (fixture->root_directory, NULL))
    {
        fprintf (stderr, "Could not create rename fixture root <%s>: error %lu.\n",
                 fixture->root_directory, (unsigned long) GetLastError ());
        return 0;
    }
    if (!CreateDirectoryA (fixture->source_directory, NULL))
    {
        fprintf (stderr, "Could not create rename fixture <%s>: error %lu.\n",
                 fixture->source_directory, (unsigned long) GetLastError ());
        cleanup_fixture (fixture);
        return 0;
    }

    file = CreateFileA (fixture->source_file, GENERIC_WRITE, 0, NULL, CREATE_NEW,
                        FILE_ATTRIBUTE_NORMAL, NULL);
    if (file == INVALID_HANDLE_VALUE)
    {
        fprintf (stderr, "Could not create nested fixture file <%s>: error %lu.\n",
                 fixture->source_file, (unsigned long) GetLastError ());
        cleanup_fixture (fixture);
        return 0;
    }
    CloseHandle (file);
    return 1;
}

static int
check_rename_result (const char *case_name, const rename_fixture_t *fixture, int result,
                     int error_number, DWORD system_error)
{
    const DWORD source_attributes = GetFileAttributesA (fixture->source_directory);
    const DWORD target_attributes = GetFileAttributesA (fixture->target_directory);

    if (result != -1)
    {
        fprintf (stderr, "%s rename unexpectedly succeeded.\n", case_name);
        return 0;
    }
    if (error_number != EBUSY)
    {
        fprintf (stderr, "%s rename reported errno %d instead of EBUSY (%d).\n",
                 case_name, error_number, EBUSY);
        return 0;
    }
    if (system_error != ERROR_SHARING_VIOLATION && system_error != ERROR_LOCK_VIOLATION)
    {
        fprintf (stderr, "%s rename reported Win32 error %lu instead of a sharing violation.\n",
                 case_name, (unsigned long) system_error);
        return 0;
    }
    if (source_attributes == INVALID_FILE_ATTRIBUTES ||
        (source_attributes & FILE_ATTRIBUTE_DIRECTORY) == 0)
    {
        fprintf (stderr, "%s rename did not leave the source directory intact.\n", case_name);
        return 0;
    }
    if (target_attributes != INVALID_FILE_ATTRIBUTES)
    {
        fprintf (stderr, "%s rename unexpectedly created the target directory.\n", case_name);
        return 0;
    }

    printf ("%s locked-directory rename passed.\n", case_name);
    return 1;
}

static int
run_ansi_case (const rename_fixture_t *fixture)
{
    DWORD system_error;
    int error_number;
    int result;

    if (!SetCurrentDirectoryA (fixture->source_directory))
    {
        fprintf (stderr, "Could not lock ANSI source directory <%s>: error %lu.\n",
                 fixture->source_directory, (unsigned long) GetLastError ());
        return 0;
    }

    errno = 0;
    SetLastError (ERROR_SUCCESS);
    result = w32_renameA (fixture->source_directory, fixture->target_directory);
    system_error = GetLastError ();
    error_number = errno;

    if (!SetCurrentDirectoryA (fixture->original_directory))
    {
        fprintf (stderr, "Could not restore the working directory after the ANSI case.\n");
        return 0;
    }

    return check_rename_result ("ANSI", fixture, result, error_number, system_error);
}

static int
to_wide_string (const char *source, wchar_t *destination, size_t destination_size)
{
    if (MultiByteToWideChar (CP_ACP, 0, source, -1, destination,
                             (int) destination_size) != 0)
        return 1;

    fprintf (stderr, "Could not convert <%s> to a wide string: error %lu.\n", source,
             (unsigned long) GetLastError ());
    return 0;
}

static int
run_wide_case (const rename_fixture_t *fixture)
{
    wchar_t wide_source_directory[MAX_PATH];
    wchar_t wide_target_directory[MAX_PATH];
    DWORD system_error;
    int error_number;
    int result;

    if (!to_wide_string (fixture->source_directory, wide_source_directory,
                         sizeof (wide_source_directory) / sizeof (wide_source_directory[0])) ||
        !to_wide_string (fixture->target_directory, wide_target_directory,
                         sizeof (wide_target_directory) / sizeof (wide_target_directory[0])) ||
        !SetCurrentDirectoryW (wide_source_directory))
    {
        fprintf (stderr, "Could not lock the wide source directory.\n");
        return 0;
    }

    errno = 0;
    SetLastError (ERROR_SUCCESS);
    result = w32_renameW (wide_source_directory, wide_target_directory);
    system_error = GetLastError ();
    error_number = errno;

    if (!SetCurrentDirectoryA (fixture->original_directory))
    {
        fprintf (stderr, "Could not restore the working directory after the wide case.\n");
        return 0;
    }

    return check_rename_result ("Wide", fixture, result, error_number, system_error);
}

int
main (void)
{
    rename_fixture_t fixture;
    int success;

    if (!prepare_fixture (&fixture, "ansi"))
        return EXIT_FAILURE;
    success = run_ansi_case (&fixture);
    if (!cleanup_fixture (&fixture))
        success = 0;
    if (!success)
        return EXIT_FAILURE;

    if (!prepare_fixture (&fixture, "wide"))
        return EXIT_FAILURE;
    success = run_wide_case (&fixture);
    if (!cleanup_fixture (&fixture))
        success = 0;
    if (!success)
        return EXIT_FAILURE;

    printf ("Windows ANSI/wide locked-directory rename regression tests passed.\n");
    return EXIT_SUCCESS;
}
