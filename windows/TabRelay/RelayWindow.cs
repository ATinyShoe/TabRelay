using System.Runtime.InteropServices;

namespace TabRelay;

internal sealed class RelayWindow : Form, IMessageFilter
{
    private readonly BluetoothHid radio = new();
    private readonly Button advertise = new() { Text = "Start Bluetooth", AutoSize = true };
    private readonly ComboBox devices = new() { DropDownStyle = ComboBoxStyle.DropDownList, Dock = DockStyle.Fill };
    private readonly Button toggle = new() { Text = "Share input", AutoSize = true };
    private readonly Label status = new() { AutoSize = true, MaximumSize = new Size(530, 0) };
    private readonly Label capture = new() { Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter,
        BackColor = Color.FromArgb(236, 240, 250), ForeColor = Color.FromArgb(36, 43, 64) };
    private readonly PendingReports pending = new();
    private KeyboardState keys = new();
    private Task writer = Task.CompletedTask;
    private string? target;
    private byte buttons;
    private int verticalWheel, horizontalWheel;
    private Point anchor, previousCursor;
    private bool started, starting, ending, closing, closeReady, hotkey;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr window, int id);

    public RelayWindow()
    {
        Text = "TabRelay"; ClientSize = new Size(590, 335); MinimumSize = new Size(510, 340);
        StartPosition = FormStartPosition.CenterScreen; Font = new Font("Segoe UI", 10);
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(20),
            ColumnCount = 1, RowCount = 6 };
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize)); layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize)); layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize)); layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.Controls.Add(new Label { Text = "TabRelay", Font = new Font("Segoe UI", 19, FontStyle.Bold), AutoSize = true });
        layout.Controls.Add(new Label { Text = "Start Bluetooth, then pair this PC in your phone or tablet’s Bluetooth settings.", AutoSize = true, MaximumSize = new Size(535, 0) });
        var actions = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill };
        actions.Controls.Add(advertise); actions.Controls.Add(toggle); layout.Controls.Add(actions);
        layout.Controls.Add(devices); layout.Controls.Add(status); layout.Controls.Add(capture); Controls.Add(layout);
        advertise.Click += async (_, _) => await StartAsync();
        toggle.Click += async (_, _) => await SwitchAsync();
        devices.SelectedIndexChanged += (_, _) => toggle.Enabled = !ending && devices.SelectedItem != null;
        radio.Changed += () => { if (IsHandleCreated && !IsDisposed) BeginInvoke(new Action(UpdateDevices)); };
        Deactivate += async (_, _) => await StopAsync();
        Move += (_, _) => { if (target != null) CenterPointer(); };
        Resize += (_, _) => { if (target != null) CenterPointer(); };
        Shown += (_, _) =>
        {
            hotkey = RegisterHotKey(Handle, 1, 0x4003, 0x50); // MOD_NOREPEAT | ALT | CONTROL
            Application.AddMessageFilter(this);
            SetIdleHelp();
        };
        toggle.Enabled = false; status.Text = "Bluetooth is stopped.";
        FormClosing += async (_, e) =>
        {
            if (closeReady) return;
            e.Cancel = true;
            if (closing) return;
            closing = true;
            await StopAsync();
            while (starting || ending) await Task.Delay(20);
            Application.RemoveMessageFilter(this);
            if (hotkey) UnregisterHotKey(Handle, 1);
            radio.Dispose(); closeReady = true; Close();
        };
    }
    private void SetIdleHelp() => capture.Text = hotkey
        ? "Ctrl + Alt + P switches between this PC and the selected device."
        : "The global shortcut is in use. Use Share input to start and Alt + Tab to return.";
    private async Task StartAsync()
    {
        if (starting || started || closing) return;
        starting = true; advertise.Enabled = false; status.Text = "Starting Bluetooth…";
        try { await radio.StartAsync(); started = true; advertise.Text = "Bluetooth started"; UpdateDevices(); }
        catch (Exception ex) { status.Text = ex.Message; advertise.Enabled = true; }
        finally { starting = false; }
    }
    private void UpdateDevices()
    {
        if (!started || closing) return;
        string? selected = devices.SelectedItem as string;
        string[] peers = radio.Peers();
        if (!devices.Items.Cast<string>().SequenceEqual(peers))
        {
            devices.Items.Clear(); devices.Items.AddRange(peers);
            if (selected != null && peers.Contains(selected)) devices.SelectedItem = selected;
            else if (peers.Length == 1) devices.SelectedIndex = 0;
        }
        if (target != null && !peers.Contains(target)) { _ = StopAsync(); return; }
        status.Text = peers.Length == 0 ? $"Bluetooth: {radio.Status}. Waiting for keyboard and mouse subscriptions." :
            target == null ? "Choose a subscribed device, then share input." : "Sending keyboard and pointer input.";
        toggle.Enabled = !ending && devices.SelectedItem != null;
    }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x312 && m.WParam.ToInt32() == 1) { _ = SwitchAsync(); return; }
        base.WndProc(ref m);
    }
    private async Task SwitchAsync()
    {
        if (ending || closing) return;
        if (target != null) { await StopAsync(); return; }
        if (devices.SelectedItem is not string peer || !radio.Peers().Contains(peer)) return;
        if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
        Activate();
        if (Form.ActiveForm != this) return;
        target = peer; keys = new(); buttons = 0; verticalWheel = horizontalWheel = 0;
        previousCursor = Cursor.Position; devices.Enabled = false; toggle.Text = "Return to PC";
        capture.Text = "Sharing input\nCtrl + Alt + P or Alt + Tab returns to the PC.";
        capture.Capture = true; Cursor.Hide(); CenterPointer(); UpdateDevices();
    }
    private void CenterPointer()
    {
        anchor = capture.PointToScreen(new Point(capture.ClientSize.Width / 2, capture.ClientSize.Height / 2));
        Cursor.Position = anchor;
    }
    private void Flush()
    {
        if (writer.IsCompleted && target != null) writer = SendPendingAsync(target);
    }
    private async Task SendPendingAsync(string peer)
    {
        await Task.Yield(); // Store the writer before the first notification or callback.
        try
        {
            while (!ending && pending.Pop() is { } next)
                await radio.SendAsync(peer, next.Keyboard, next.Value);
        }
        catch (Exception ex)
        {
            pending.Clear();
            if (!ending) BeginInvoke(new Action(async () => { await StopAsync(); status.Text = ex.Message; }));
        }
    }
    private async Task StopAsync()
    {
        if (target == null || ending) return;
        string peer = target; target = null; ending = true;
        capture.Capture = false; Cursor.Show(); Cursor.Position = previousCursor;
        pending.Clear(); devices.Enabled = true; toggle.Enabled = false; toggle.Text = "Share input"; SetIdleHelp();
        await writer;
        // Attempt both releases independently even if a subscription disappeared.
        foreach (bool keyboard in new[] { true, false })
            try { await radio.SendAsync(peer, keyboard, new byte[keyboard ? 8 : 5]); }
            catch (Exception) { /* A disconnected device cannot accept its final report. */ }
        ending = false; UpdateDevices();
    }
    public bool PreFilterMessage(ref Message m)
    {
        if (target == null || !ContainsFocus || ending) return false;
        try
        {
            long bits = m.LParam.ToInt64();
            if (m.Msg is 0x100 or 0x101 or 0x104 or 0x105)
            {
                bool down = m.Msg is 0x100 or 0x104;
                byte usage = KeyboardState.Usage((int)(bits >> 16) & 0xff, (bits & (1L << 24)) != 0, m.WParam.ToInt32());
                var report = keys.Change(usage, down);
                if (report != null) { pending.Keyboard(report); Flush(); }
                return true;
            }
            if (m.Msg == 0x200)
            {
                var position = Cursor.Position; int dx = position.X - anchor.X, dy = position.Y - anchor.Y;
                if (dx != 0 || dy != 0)
                { Cursor.Position = anchor; pending.Pointer(buttons, dx, dy, 0, 0); Flush(); }
                return true;
            }
            if (m.Msg is 0x20a or 0x20e)
            {
                ref int remainder = ref (m.Msg == 0x20a ? ref verticalWheel : ref horizontalWheel);
                remainder += (short)(m.WParam.ToInt64() >> 16);
                int steps = remainder / 120; remainder %= 120;
                if (steps != 0) { pending.Pointer(buttons, 0, 0, m.Msg == 0x20a ? steps : 0, m.Msg == 0x20e ? steps : 0); Flush(); }
                return true;
            }
            if (m.Msg is >= 0x201 and <= 0x209)
            {
                int index = (m.Msg - 0x201) / 3, action = (m.Msg - 0x201) % 3;
                int mask = 1 << index;
                buttons = (byte)(action == 1 ? buttons & ~mask : buttons | mask);
                pending.Pointer(buttons, 0, 0, 0, 0); Flush(); return true;
            }
        }
        catch (Exception ex)
        { _ = StopAsync(); status.Text = ex.Message; return true; }
        return false;
    }
}
