namespace TabRelay;

internal sealed class KeyboardState
{
    // Set 1 physical scan codes, index 0x00 through 0x58, mapped to USB HID usages.
    private static readonly byte[] Normal =
    [
        0,41,30,31,32,33,34,35,36,37,38,39,45,46,42,43,
        20,26,8,21,23,28,24,12,18,19,47,48,40,224,4,22,
        7,9,10,11,13,14,15,51,52,53,225,49,29,27,6,25,
        5,17,16,54,55,56,229,85,226,44,57,58,59,60,61,62,
        63,64,65,66,67,83,71,95,96,97,86,92,93,94,87,89,
        90,91,98,99,0,0,100,68,69
    ];
    private readonly SortedSet<byte> held = [];
    private byte modifiers;

    public static byte Usage(int scan, bool extended, int virtualKey)
    {
        if (virtualKey == 0x13) return 72; // Pause
        if (virtualKey == 0x2c) return 70; // Print Screen
        if (!extended) return (uint)scan < Normal.Length ? Normal[scan] : (byte)0;
        return scan switch
        {
            0x1c => 88, 0x1d => 228, 0x35 => 84, 0x38 => 230, 0x47 => 74,
            0x48 => 82, 0x49 => 75, 0x4b => 80, 0x4d => 79, 0x4f => 77,
            0x50 => 81, 0x51 => 78, 0x52 => 73, 0x53 => 76,
            0x5b => 227, 0x5c => 231, 0x5d => 101, _ => 0
        };
    }

    public byte[]? Change(byte usage, bool down)
    {
        if (usage == 0) return null;
        if (usage is >= 224 and <= 231)
        {
            int mask = 1 << (usage - 224);
            byte next = (byte)(down ? modifiers | mask : modifiers & ~mask);
            if (next == modifiers) return null;
            modifiers = next;
        }
        else if (!(down ? held.Add(usage) : held.Remove(usage))) return null;

        byte[] report = new byte[8];
        report[0] = modifiers;
        if (held.Count > 6) Array.Fill(report, (byte)1, 2, 6);
        else held.CopyTo(report, 2);
        return report;
    }
}

// Each BLE input characteristic carries its own Report Reference. The payload has no ID prefix.
internal sealed class PendingReports
{
    private sealed class Item
    {
        public byte[]? Keys;
        public byte Buttons;
        public int X, Y, Wheel, Pan;
    }
    private readonly LinkedList<Item> items = [];
    public void Clear() => items.Clear();
    public void Keyboard(byte[] report) => Append(new Item { Keys = report });
    public void Pointer(byte buttons, int dx, int dy, int wheel, int pan)
    {
        var tail = items.Last?.Value;
        if (tail is null || tail.Keys != null || tail.Buttons != buttons)
            tail = Append(new Item { Buttons = buttons });
        tail.X = checked(tail.X + dx); tail.Y = checked(tail.Y + dy);
        tail.Wheel = checked(tail.Wheel + wheel); tail.Pan = checked(tail.Pan + pan);
    }
    private Item Append(Item item)
    {
        if (items.Count >= 256) throw new InvalidOperationException("Bluetooth input queue is full.");
        items.AddLast(item);
        return item;
    }
    private static byte Take(ref int value)
    {
        int chunk = Math.Clamp(value, -127, 127);
        value -= chunk;
        return unchecked((byte)(sbyte)chunk);
    }
    public (bool Keyboard, byte[] Value)? Pop()
    {
        var head = items.First?.Value;
        if (head == null) return null;
        if (head.Keys != null) { items.RemoveFirst(); return (true, head.Keys); }
        byte[] value = [head.Buttons, Take(ref head.X), Take(ref head.Y), Take(ref head.Wheel), Take(ref head.Pan)];
        if ((head.X | head.Y | head.Wheel | head.Pan) == 0) items.RemoveFirst();
        return (false, value);
    }
}
