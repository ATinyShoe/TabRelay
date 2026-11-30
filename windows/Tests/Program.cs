using TabRelay;
static void Check(bool ok, string message) { if (!ok) throw new Exception(message); }
var k = new KeyboardState();
Check(KeyboardState.Usage(0x1e, false, 0x41) == 4 && KeyboardState.Usage(0x48, true, 0) == 82, "physical keys");
Check(KeyboardState.Usage(0x38, true, 0) == 230 && KeyboardState.Usage(0x01, false, 0) == 41, "right Alt and Escape");
Check(k.Change(224, true)![0] == 1 && k.Change(6, true)!.SequenceEqual(new byte[] {1,0,6,0,0,0,0,0}), "Ctrl+C");
Check(k.Change(6, true) == null && k.Change(6, false)![2] == 0 && k.Change(224, false)!.All(x => x == 0), "repeat and release");
for (byte i = 4; i <= 10; i++) k.Change(i, true);
Check(k.Change(224, true)!.Skip(2).All(x => x == 1), "rollover");
Check(k.Change(10, false)!.Skip(2).SequenceEqual(new byte[] {4,5,6,7,8,9}), "rollover recovery");
var q = new PendingReports();
q.Pointer(0, 101, -114, 0, 0); q.Pointer(0, 180, -151, 1, -1);
q.Pointer(1, 0, 0, 0, 0); q.Keyboard(new byte[8]); q.Pointer(0, 0, 0, 0, 0);
int x = 0, y = 0;
for (int i = 0; i < 3; i++)
{
    var step = q.Pop()!.Value;
    Check(!step.Keyboard && step.Value[0] == 0, "motion before click");
    x += (sbyte)step.Value[1]; y += (sbyte)step.Value[2];
}
Check(x == 281 && y == -265, "overflow splitting preserves full travel");
Check(q.Pop()!.Value.Value[0] == 1 && q.Pop()!.Value.Keyboard && q.Pop()!.Value.Value[0] == 0 && q.Pop() == null, "button/key ordering");
q.Pointer(1, 1, 0, 0, 0); q.Clear(); Check(q.Pop() == null, "stop drops pending input");
Console.WriteLine("PASS: Windows HID key mapping, rollover, releases, pointer coalescing and packet ordering.");
