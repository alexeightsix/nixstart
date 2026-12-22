// Akai MPK mini 3 over WinMM: program read/write (SysEx) plus live note/CC input.
// Program layout from MPK3 Settings (github.com/tsmetana/mpk3-settings): a 254-byte
// message; pad N's note is at byte 44 + 3 * (N - 1).
//
// One input and one output handle stay open for the life of the process. SysEx
// replies can arrive split across several input buffers, so they are reassembled
// until F7 before being matched to a query.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

public static class Mpk3
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct MIDIINCAPS { public ushort wMid, wPid; public uint vDriverVersion; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string szPname; public uint dwSupport; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct MIDIOUTCAPS { public ushort wMid, wPid; public uint vDriverVersion; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string szPname; public ushort wTechnology, wVoices, wNotes, wChannelMask; public uint dwSupport; }
    [StructLayout(LayoutKind.Sequential)]
    struct MIDIHDR { public IntPtr lpData; public uint dwBufferLength, dwBytesRecorded; public IntPtr dwUser; public uint dwFlags; public IntPtr lpNext, reserved; public uint dwOffset; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 8)] public IntPtr[] dwReserved; }

    [DllImport("winmm.dll")] static extern uint midiInGetNumDevs();
    [DllImport("winmm.dll")] static extern uint midiOutGetNumDevs();
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)] static extern uint midiInGetDevCaps(UIntPtr id, out MIDIINCAPS caps, uint size);
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)] static extern uint midiOutGetDevCaps(UIntPtr id, out MIDIOUTCAPS caps, uint size);
    [DllImport("winmm.dll")] static extern uint midiInOpen(out IntPtr h, uint id, IntPtr cb, IntPtr inst, uint flags);
    [DllImport("winmm.dll")] static extern uint midiOutOpen(out IntPtr h, uint id, IntPtr cb, IntPtr inst, uint flags);
    [DllImport("winmm.dll")] static extern uint midiInClose(IntPtr h);
    [DllImport("winmm.dll")] static extern uint midiOutClose(IntPtr h);
    [DllImport("winmm.dll")] static extern uint midiInStart(IntPtr h);
    [DllImport("winmm.dll")] static extern uint midiInStop(IntPtr h);
    [DllImport("winmm.dll")] static extern uint midiInReset(IntPtr h);
    [DllImport("winmm.dll")] static extern uint midiInPrepareHeader(IntPtr h, IntPtr hdr, uint size);
    [DllImport("winmm.dll")] static extern uint midiInUnprepareHeader(IntPtr h, IntPtr hdr, uint size);
    [DllImport("winmm.dll")] static extern uint midiInAddBuffer(IntPtr h, IntPtr hdr, uint size);
    [DllImport("winmm.dll")] static extern uint midiOutPrepareHeader(IntPtr h, IntPtr hdr, uint size);
    [DllImport("winmm.dll")] static extern uint midiOutUnprepareHeader(IntPtr h, IntPtr hdr, uint size);
    [DllImport("winmm.dll")] static extern uint midiOutLongMsg(IntPtr h, IntPtr hdr, uint size);
    [DllImport("winmm.dll")] static extern uint midiOutReset(IntPtr h);

    delegate void MidiInProc(IntPtr h, uint msg, IntPtr inst, IntPtr p1, IntPtr p2);
    const uint CALLBACK_FUNCTION = 0x30000, MIM_DATA = 0x3C3, MIM_LONGDATA = 0x3C4, MHDR_DONE = 1;
    const int BufLen = 512, BufCount = 8;
    public const int MsgLen = 254;
    static readonly uint HdrSize = (uint)Marshal.SizeOf(typeof(MIDIHDR));

    static readonly object gate = new object();
    static MidiInProc proc;                       // kept referenced so the GC can't collect it
    static IntPtr hIn = IntPtr.Zero, hOut = IntPtr.Zero;
    static IntPtr[] hdrs = new IntPtr[0];
    static Thread requeue;
    static volatile bool running;
    static readonly Queue<IntPtr> doneHdrs = new Queue<IntPtr>();
    static readonly AutoResetEvent hdrSignal = new AutoResetEvent(false);
    static readonly List<byte> sysexAcc = new List<byte>();
    static readonly Queue<byte[]> sysexIn = new Queue<byte[]>();
    static readonly AutoResetEvent sysexSignal = new AutoResetEvent(false);
    static readonly Queue<int[]> events = new Queue<int[]>();

    public static List<string> Ports()
    {
        var l = new List<string>();
        for (uint i = 0; i < midiInGetNumDevs(); i++) { MIDIINCAPS c; midiInGetDevCaps((UIntPtr)i, out c, (uint)Marshal.SizeOf(typeof(MIDIINCAPS))); l.Add("in " + i + ": " + c.szPname); }
        for (uint i = 0; i < midiOutGetNumDevs(); i++) { MIDIOUTCAPS c; midiOutGetDevCaps((UIntPtr)i, out c, (uint)Marshal.SizeOf(typeof(MIDIOUTCAPS))); l.Add("out " + i + ": " + c.szPname); }
        return l;
    }
    static int FindIn() { for (uint i = 0; i < midiInGetNumDevs(); i++) { MIDIINCAPS c; midiInGetDevCaps((UIntPtr)i, out c, (uint)Marshal.SizeOf(typeof(MIDIINCAPS))); if (c.szPname.StartsWith("MPK mini 3")) return (int)i; } return -1; }
    static int FindOut() { for (uint i = 0; i < midiOutGetNumDevs(); i++) { MIDIOUTCAPS c; midiOutGetDevCaps((UIntPtr)i, out c, (uint)Marshal.SizeOf(typeof(MIDIOUTCAPS))); if (c.szPname.StartsWith("MPK mini 3")) return (int)i; } return -1; }
    static void Check(uint r, string what) { if (r != 0) throw new Exception(what + " failed (MMSYSERR " + r + ")"); }

    // ---- connection ----
    public static bool IsOpen { get { return hIn != IntPtr.Zero && hOut != IntPtr.Zero; } }

    public static void Open()
    {
        lock (gate)
        {
            if (IsOpen) return;
            int iIn = FindIn(), iOut = FindOut();
            if (iIn < 0 || iOut < 0) throw new Exception("MPK mini 3 not found. Is it plugged in?");
            if (proc == null) proc = OnMidi;
            Check(midiInOpen(out hIn, (uint)iIn, Marshal.GetFunctionPointerForDelegate(proc), IntPtr.Zero, CALLBACK_FUNCTION), "midiInOpen");
            try { Check(midiOutOpen(out hOut, (uint)iOut, IntPtr.Zero, IntPtr.Zero, 0), "midiOutOpen"); }
            catch { midiInClose(hIn); hIn = IntPtr.Zero; throw; }
            hdrs = new IntPtr[BufCount];
            for (int i = 0; i < BufCount; i++)
            {
                var h = new MIDIHDR { lpData = Marshal.AllocHGlobal(BufLen), dwBufferLength = BufLen, dwReserved = new IntPtr[8] };
                hdrs[i] = Marshal.AllocHGlobal((int)HdrSize);
                Marshal.StructureToPtr(h, hdrs[i], false);
                midiInPrepareHeader(hIn, hdrs[i], HdrSize);
                midiInAddBuffer(hIn, hdrs[i], HdrSize);
            }
            running = true;
            requeue = new Thread(RequeueLoop) { IsBackground = true, Name = "mpk-sysex" };
            requeue.Start();
            midiInStart(hIn);
        }
    }

    public static void Close()
    {
        lock (gate)
        {
            if (!IsOpen) return;
            running = false; hdrSignal.Set();
            if (requeue != null) requeue.Join(1000);
            midiInStop(hIn); midiInReset(hIn);
            foreach (var p in hdrs)
            {
                midiInUnprepareHeader(hIn, p, HdrSize);
                var h = (MIDIHDR)Marshal.PtrToStructure(p, typeof(MIDIHDR));
                Marshal.FreeHGlobal(h.lpData); Marshal.FreeHGlobal(p);
            }
            hdrs = new IntPtr[0];
            midiInClose(hIn); hIn = IntPtr.Zero;
            midiOutReset(hOut); midiOutClose(hOut); hOut = IntPtr.Zero;
        }
    }

    // WinMM callback: keep it minimal (no WinMM calls allowed here).
    static void OnMidi(IntPtr h, uint msg, IntPtr inst, IntPtr p1, IntPtr p2)
    {
        if (msg == MIM_DATA)
        {
            uint d = (uint)p1.ToInt64();
            int status = (int)(d & 0xF0), ch = (int)(d & 0x0F) + 1, d1 = (int)((d >> 8) & 0x7F), d2 = (int)((d >> 16) & 0x7F);
            int kind;
            if (status == 0x90) kind = d2 > 0 ? 1 : 0;
            else if (status == 0x80) kind = 0;
            else if (status == 0xB0) kind = 2;
            else return;
            lock (events) { if (events.Count < 4000) events.Enqueue(new[] { kind, ch, d1, d2 }); }
        }
        else if (msg == MIM_LONGDATA)
        {
            lock (doneHdrs) doneHdrs.Enqueue(p1);
            hdrSignal.Set();
        }
    }

    // Copies finished SysEx buffers, stitches messages together and hands the buffers back.
    static void RequeueLoop()
    {
        while (running)
        {
            hdrSignal.WaitOne(200);
            while (true)
            {
                IntPtr p;
                lock (doneHdrs) { if (doneHdrs.Count == 0) break; p = doneHdrs.Dequeue(); }
                var h = (MIDIHDR)Marshal.PtrToStructure(p, typeof(MIDIHDR));
                if (h.dwBytesRecorded > 0)
                {
                    var chunk = new byte[h.dwBytesRecorded];
                    Marshal.Copy(h.lpData, chunk, 0, chunk.Length);
                    foreach (var b in chunk)
                    {
                        if (b == 0xF0) sysexAcc.Clear();
                        sysexAcc.Add(b);
                        if (b == 0xF7)
                        {
                            if (sysexAcc.Count > 0 && sysexAcc[0] == 0xF0) { lock (sysexIn) { sysexIn.Enqueue(sysexAcc.ToArray()); } sysexSignal.Set(); }
                            sysexAcc.Clear();
                        }
                    }
                }
                if (!running) break;
                midiInUnprepareHeader(hIn, p, HdrSize);
                h.dwBytesRecorded = 0; h.dwFlags = 0;
                Marshal.StructureToPtr(h, p, false);
                midiInPrepareHeader(hIn, p, HdrSize);
                midiInAddBuffer(hIn, p, HdrSize);
            }
        }
    }

    static void SendSysex(byte[] msg)
    {
        IntPtr data = Marshal.AllocHGlobal(msg.Length);
        Marshal.Copy(msg, 0, data, msg.Length);
        var h = new MIDIHDR { lpData = data, dwBufferLength = (uint)msg.Length, dwReserved = new IntPtr[8] };
        IntPtr hdr = Marshal.AllocHGlobal((int)HdrSize);
        Marshal.StructureToPtr(h, hdr, false);
        try
        {
            Check(midiOutPrepareHeader(hOut, hdr, HdrSize), "midiOutPrepareHeader");
            Check(midiOutLongMsg(hOut, hdr, HdrSize), "midiOutLongMsg");
            for (int i = 0; i < 400; i++) { if ((((MIDIHDR)Marshal.PtrToStructure(hdr, typeof(MIDIHDR))).dwFlags & MHDR_DONE) != 0) break; Thread.Sleep(5); }
            midiOutUnprepareHeader(hOut, hdr, HdrSize);
        }
        finally { Marshal.FreeHGlobal(hdr); Marshal.FreeHGlobal(data); }
    }

    // ---- programs ----
    public static byte[] Read(int pgm)
    {
        if (pgm < 0 || pgm > 8) throw new ArgumentException("program 0-8");
        lock (gate)
        {
            Open();
            for (int attempt = 0; attempt < 4; attempt++)
            {
                lock (sysexIn) sysexIn.Clear();
                SendSysex(new byte[] { 0xF0, 0x47, 0x7F, 0x49, 0x66, 0x00, 0x01, (byte)pgm, 0xF7 });
                var deadline = DateTime.UtcNow.AddMilliseconds(1500);
                while (DateTime.UtcNow < deadline)
                {
                    byte[] m = null;
                    lock (sysexIn) { if (sysexIn.Count > 0) m = sysexIn.Dequeue(); }
                    if (m == null) { sysexSignal.WaitOne(50); continue; }
                    if (m.Length == MsgLen && m[1] == 0x47 && m[2] == 0x00 && m[3] == 0x49 && m[4] == 0x67 && m[7] == pgm) return m;
                }
            }
            throw new Exception("No reply from the MPK for program " + pgm);
        }
    }

    // Writes a 254-byte program message (as read) to program slot pgm.
    public static void Write(int pgm, byte[] msg)
    {
        if (pgm < 0 || pgm > 8) throw new ArgumentException("program 0-8");
        if (msg == null || msg.Length != MsgLen) throw new ArgumentException("message must be 254 bytes");
        var m = (byte[])msg.Clone();
        m[0] = 0xF0; m[1] = 0x47; m[2] = 0x7F; m[3] = 0x49; m[4] = 0x64; m[5] = 0x01; m[6] = 0x76; m[7] = (byte)pgm; m[253] = 0xF7;
        for (int i = 1; i < 253; i++) if (m[i] > 0x7F) throw new ArgumentException("data byte " + i + " out of range");
        lock (gate) { Open(); SendSysex(m); }
    }

    // ---- live input ----
    // Returns and clears queued events as [kind(0 off,1 on,2 cc), channel, data1, data2].
    public static int[][] Drain()
    {
        if (!IsOpen) { try { Open(); } catch { } }
        lock (events) { var a = events.ToArray(); events.Clear(); return a; }
    }
}
