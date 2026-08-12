using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;

namespace McWin32.TerminalTests
{
    public static class ConsoleInput
    {
        private const ushort KeyEvent = 0x0001;
        private const uint CtrlCEvent = 0;
        private const uint GenericWrite = 0x40000000;
        private const uint ShareRead = 0x00000001;
        private const uint ShareWrite = 0x00000002;
        private const uint OpenExisting = 3;

        private static readonly IntPtr InvalidHandle = new IntPtr(-1);
        private static IntPtr inputHandle = InvalidHandle;

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool FreeConsole();

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool AttachConsole(uint processId);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateFileW(
            string fileName,
            uint desiredAccess,
            uint shareMode,
            IntPtr securityAttributes,
            uint creationDisposition,
            uint flags,
            IntPtr templateFile);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr objectHandle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleCtrlHandler(IntPtr handlerRoutine, bool add);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GenerateConsoleCtrlEvent(uint controlEvent, uint processGroupId);

        [DllImport("kernel32.dll", EntryPoint = "WriteConsoleInputW", SetLastError = true)]
        private static extern bool WriteConsoleInput(
            IntPtr consoleInput,
            ConsoleInputRecord[] records,
            uint recordCount,
            out uint recordsWritten);

        [StructLayout(LayoutKind.Explicit)]
        private struct ConsoleInputRecord
        {
            [FieldOffset(0)]
            public ushort EventType;

            [FieldOffset(4)]
            public ConsoleKeyEvent KeyEvent;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct ConsoleKeyEvent
        {
            [MarshalAs(UnmanagedType.Bool)]
            public bool KeyDown;

            public ushort RepeatCount;
            public ushort VirtualKey;
            public ushort ScanCode;
            public char UnicodeChar;
            public uint ControlKeyState;
        }

        public static void Connect(uint processId)
        {
            Disconnect();

            if (!AttachConsole(processId))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(),
                    "Could not attach to the test terminal console.");
            }

            inputHandle = CreateFileW(
                "CONIN$",
                GenericWrite,
                ShareRead | ShareWrite,
                IntPtr.Zero,
                OpenExisting,
                0,
                IntPtr.Zero);

            if (inputHandle == InvalidHandle)
            {
                int error = Marshal.GetLastWin32Error();
                FreeConsole();
                throw new Win32Exception(error, "Could not open the test terminal input buffer.");
            }
        }

        public static void Disconnect()
        {
            if (inputHandle != InvalidHandle)
            {
                CloseHandle(inputHandle);
                inputHandle = InvalidHandle;
            }

            FreeConsole();
        }

        public static void SendText(string text, int delayMilliseconds)
        {
            if (text == null)
            {
                throw new ArgumentNullException(nameof(text));
            }

            foreach (char character in text)
            {
                SendKey(0, character, 0);
                if (delayMilliseconds > 0)
                {
                    Thread.Sleep(delayMilliseconds);
                }
            }
        }

        public static void SendKey(ushort virtualKey, char unicodeChar, uint controlKeyState)
        {
            EnsureConnected();

            var records = new[]
            {
                CreateKeyRecord(true, virtualKey, unicodeChar, controlKeyState),
                CreateKeyRecord(false, virtualKey, unicodeChar, controlKeyState),
            };

            if (!WriteConsoleInput(inputHandle, records, (uint)records.Length, out uint written))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(),
                    "Could not write to the test terminal input buffer.");
            }

            if (written != records.Length)
            {
                throw new InvalidOperationException(
                    $"Wrote {written} of {records.Length} console input records.");
            }
        }

        public static void SendCtrlC()
        {
            EnsureConnected();

            // The helper shares the target console and must survive the event it generates.
            if (!SetConsoleCtrlHandler(IntPtr.Zero, true))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(),
                    "Could not make the console input helper ignore Ctrl+C.");
            }

            if (!GenerateConsoleCtrlEvent(CtrlCEvent, 0))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(),
                    "Could not generate Ctrl+C in the test terminal console.");
            }
        }

        private static void EnsureConnected()
        {
            if (inputHandle == InvalidHandle)
            {
                throw new InvalidOperationException("Console input is not connected.");
            }
        }

        private static ConsoleInputRecord CreateKeyRecord(
            bool keyDown,
            ushort virtualKey,
            char unicodeChar,
            uint controlKeyState)
        {
            return new ConsoleInputRecord
            {
                EventType = KeyEvent,
                KeyEvent = new ConsoleKeyEvent
                {
                    KeyDown = keyDown,
                    RepeatCount = 1,
                    VirtualKey = virtualKey,
                    ScanCode = 0,
                    UnicodeChar = unicodeChar,
                    ControlKeyState = controlKeyState,
                },
            };
        }
    }
}
