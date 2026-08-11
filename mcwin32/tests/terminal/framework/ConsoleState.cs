using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace McWin32.TerminalTests
{
    public sealed class ConsoleScreenBufferState
    {
        public int BufferColumns { get; set; }
        public int BufferRows { get; set; }
        public int CursorX { get; set; }
        public int CursorY { get; set; }
        public int WindowLeft { get; set; }
        public int WindowTop { get; set; }
        public int WindowRight { get; set; }
        public int WindowBottom { get; set; }
        public int WindowColumns { get; set; }
        public int WindowRows { get; set; }
        public int MaximumWindowColumns { get; set; }
        public int MaximumWindowRows { get; set; }
        public int Attributes { get; set; }
    }

    public static class ConsoleState
    {
        private const uint GenericRead = 0x80000000;
        private const uint ShareRead = 0x00000001;
        private const uint ShareWrite = 0x00000002;
        private const uint OpenExisting = 3;

        private static readonly IntPtr InvalidHandle = new IntPtr(-1);
        private static bool attached;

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
        private static extern bool GetConsoleScreenBufferInfo(
            IntPtr consoleOutput,
            out NativeConsoleScreenBufferInfo state);

        [StructLayout(LayoutKind.Sequential)]
        private struct Coordinate
        {
            public short X;
            public short Y;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SmallRectangle
        {
            public short Left;
            public short Top;
            public short Right;
            public short Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct NativeConsoleScreenBufferInfo
        {
            public Coordinate Size;
            public Coordinate CursorPosition;
            public ushort Attributes;
            public SmallRectangle Window;
            public Coordinate MaximumWindowSize;
        }

        public static void Connect(uint processId)
        {
            if (attached)
            {
                Disconnect();
            }
            else
            {
                FreeConsole();
            }

            if (!AttachConsole(processId))
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(),
                    "Could not attach to the test terminal console.");
            }

            attached = true;
        }

        public static void Disconnect()
        {
            if (!attached)
            {
                return;
            }

            FreeConsole();
            attached = false;
        }

        public static ConsoleScreenBufferState CaptureCurrent()
        {
            IntPtr outputHandle = CreateFileW(
                "CONOUT$",
                GenericRead,
                ShareRead | ShareWrite,
                IntPtr.Zero,
                OpenExisting,
                0,
                IntPtr.Zero);

            if (outputHandle == InvalidHandle)
            {
                throw new Win32Exception(Marshal.GetLastWin32Error(),
                    "Could not open the test terminal output buffer.");
            }

            try
            {
                if (!GetConsoleScreenBufferInfo(outputHandle, out NativeConsoleScreenBufferInfo state))
                {
                    throw new Win32Exception(Marshal.GetLastWin32Error(),
                        "Could not read the test terminal screen-buffer state.");
                }

                return new ConsoleScreenBufferState
                {
                    BufferColumns = state.Size.X,
                    BufferRows = state.Size.Y,
                    CursorX = state.CursorPosition.X,
                    CursorY = state.CursorPosition.Y,
                    WindowLeft = state.Window.Left,
                    WindowTop = state.Window.Top,
                    WindowRight = state.Window.Right,
                    WindowBottom = state.Window.Bottom,
                    WindowColumns = state.Window.Right - state.Window.Left + 1,
                    WindowRows = state.Window.Bottom - state.Window.Top + 1,
                    MaximumWindowColumns = state.MaximumWindowSize.X,
                    MaximumWindowRows = state.MaximumWindowSize.Y,
                    Attributes = state.Attributes,
                };
            }
            finally
            {
                CloseHandle(outputHandle);
            }
        }
    }
}
