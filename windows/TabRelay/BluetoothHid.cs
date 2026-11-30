using System.Collections.Concurrent;
using System.Globalization;
using System.Reflection;
using System.Text.RegularExpressions;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Devices.Radios;
using Windows.Storage.Streams;

namespace TabRelay;

internal sealed class BluetoothHid : IDisposable
{
    private const GattProtectionLevel Encrypted = GattProtectionLevel.EncryptionRequired;
    private readonly ConcurrentDictionary<string, bool> suspended = new();
    private readonly ConcurrentDictionary<string, byte[]> keyboardState = new(), pointerState = new();
    private readonly ConcurrentDictionary<string, byte> leds = new();
    private GattServiceProvider? hid, battery;
    private GattLocalCharacteristic? keyboard, pointer;
    public event Action? Changed;
    public string Status => hid?.AdvertisementStatus.ToString() ?? "Stopped";
    private static Guid Uuid(ushort value) => new($"{value:x8}-0000-1000-8000-00805f9b34fb");
    private static IBuffer Buffer(byte[] bytes)
    {
        using var writer = new DataWriter();
        writer.WriteBytes(bytes);
        return writer.DetachBuffer();
    }

    private static byte[] ReportMap()
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("TabRelay.HidReportMap")!;
        using var reader = new StreamReader(stream);
        string map = Regex.Replace(reader.ReadToEnd(), @"//[^\r\n]*", "");
        return Regex.Matches(map, @"0x([0-9a-fA-F]{2})").Select(m =>
            byte.Parse(m.Groups[1].Value, NumberStyles.HexNumber, CultureInfo.InvariantCulture)).ToArray();
    }
    public async Task StartAsync()
    {
        var adapter = await BluetoothAdapter.GetDefaultAsync();
        if (adapter == null) throw new InvalidOperationException("No Bluetooth adapter was found.");
        if (!adapter.IsPeripheralRoleSupported)
            throw new InvalidOperationException("This Bluetooth adapter does not support the LE peripheral role.");
        var radio = await adapter.GetRadioAsync();
        if (radio != null && radio.State != RadioState.On) throw new InvalidOperationException("Turn on Bluetooth first.");

        try
        {
            hid = await Service(0x1812);
            await Static(hid, 0x2a4a, [0x11, 0x01, 0, 2]); // HID 1.11, normally connectable
            await Static(hid, 0x2a4b, ReportMap());
            var control = await Characteristic(hid, 0x2a4c, GattCharacteristicProperties.WriteWithoutResponse);
            control.WriteRequested += (_, e) => WriteByte(e, (peer, value) =>
            {
                if (value > 1) return false;
                suspended[peer] = value == 0;
                Changed?.Invoke();
                return true;
            });
            keyboard = await Input(1, keyboardState, 8);
            pointer = await Input(2, pointerState, 5);
            var output = await Characteristic(hid, 0x2a4d, GattCharacteristicProperties.Read |
                GattCharacteristicProperties.Write | GattCharacteristicProperties.WriteWithoutResponse);
            await Reference(output, 1, 2);
            output.ReadRequested += (_, e) => Read(e, peer => [leds.GetValueOrDefault(peer)]);
            output.WriteRequested += (_, e) => WriteByte(e, (peer, value) => { leds[peer] = value; return true; });

            battery = await Service(0x180f);
            var level = await Characteristic(battery, 0x2a19, GattCharacteristicProperties.Read);
            level.ReadRequested += (_, e) => Read(e, _ =>
            {
                float percent = SystemInformation.PowerStatus.BatteryLifePercent;
                return [(byte)(percent is >= 0 and <= 1 ? percent * 100 : 100)];
            });
            battery.StartAdvertising(new GattServiceProviderAdvertisingParameters { IsConnectable = true, IsDiscoverable = false });
            hid.AdvertisementStatusChanged += (_, _) => Changed?.Invoke();
            hid.StartAdvertising(new GattServiceProviderAdvertisingParameters { IsConnectable = true, IsDiscoverable = true });
        }
        catch { Dispose(); throw; }
    }
    private static async Task<GattServiceProvider> Service(ushort uuid)
    {
        var r = await GattServiceProvider.CreateAsync(Uuid(uuid));
        if (r.Error != BluetoothError.Success) throw new InvalidOperationException($"BLE service {uuid:X4}: {r.Error}");
        return r.ServiceProvider;
    }
    private static async Task<GattLocalCharacteristic> Characteristic(GattServiceProvider service, ushort uuid,
        GattCharacteristicProperties properties, byte[]? data = null)
    {
        var parameters = new GattLocalCharacteristicParameters { CharacteristicProperties = properties,
            ReadProtectionLevel = Encrypted, WriteProtectionLevel = Encrypted };
        if (data != null) parameters.StaticValue = Buffer(data);
        var r = await service.Service.CreateCharacteristicAsync(Uuid(uuid), parameters);
        if (r.Error != BluetoothError.Success) throw new InvalidOperationException($"BLE characteristic {uuid:X4}: {r.Error}");
        return r.Characteristic;
    }
    private static Task<GattLocalCharacteristic> Static(GattServiceProvider service, ushort uuid, byte[] value) =>
        Characteristic(service, uuid, GattCharacteristicProperties.Read, value);
    private static async Task Reference(GattLocalCharacteristic c, byte id, byte kind)
    {
        var r = await c.CreateDescriptorAsync(Uuid(0x2908), new GattLocalDescriptorParameters
            { StaticValue = Buffer([id, kind]), ReadProtectionLevel = Encrypted });
        if (r.Error != BluetoothError.Success) throw new InvalidOperationException($"BLE report reference: {r.Error}");
    }
    private async Task<GattLocalCharacteristic> Input(byte id, ConcurrentDictionary<string,byte[]> current, int length)
    {
        var c = await Characteristic(hid!, 0x2a4d, GattCharacteristicProperties.Read | GattCharacteristicProperties.Notify);
        await Reference(c, id, 1);
        c.ReadRequested += (_, e) => Read(e, peer => current.GetValueOrDefault(peer) ?? new byte[length]);
        c.SubscribedClientsChanged += (_, _) => Changed?.Invoke();
        return c;
    }

    private static async void Read(GattReadRequestedEventArgs e, Func<string,byte[]> value)
    {
        var deferral = e.GetDeferral();
        try
        {
            var request = await e.GetRequestAsync();
            if (request == null) return;
            var data = value(e.Session.DeviceId.Id);
            if (request.Offset > data.Length) request.RespondWithProtocolError(7); // Invalid Offset
            else request.RespondWithValue(Buffer(data[(int)request.Offset..]));
        }
        catch (Exception) { /* The peer can disconnect before the request completes. */ }
        finally { deferral.Complete(); }
    }
    private static async void WriteByte(GattWriteRequestedEventArgs e, Func<string,byte,bool> apply)
    {
        var deferral = e.GetDeferral();
        try
        {
            var request = await e.GetRequestAsync();
            if (request == null) return;
            bool valid = request.Offset == 0 && request.Value.Length == 1;
            if (valid)
            {
                using var reader = DataReader.FromBuffer(request.Value);
                valid = apply(e.Session.DeviceId.Id, reader.ReadByte());
            }
            if (request.Option == GattWriteOption.WriteWithResponse)
            {
                if (valid) request.Respond();
                else request.RespondWithProtocolError(0x0d);
            }
        }
        catch (Exception) { /* The peer can disconnect during the transaction. */ }
        finally { deferral.Complete(); }
    }
    public string[] Peers()
    {
        if (keyboard == null || pointer == null) return [];
        var keys = keyboard.SubscribedClients.Select(c => c.Session.DeviceId.Id);
        var mice = pointer.SubscribedClients.Select(c => c.Session.DeviceId.Id);
        return keys.Intersect(mice).Where(id => !suspended.GetValueOrDefault(id)).Order().ToArray();
    }
    public async Task SendAsync(string id, bool isKeyboard, byte[] value)
    {
        var c = isKeyboard ? keyboard : pointer;
        var peer = c?.SubscribedClients.FirstOrDefault(client => client.Session.DeviceId.Id == id);
        if (c == null || peer == null || suspended.GetValueOrDefault(id))
            throw new InvalidOperationException("The selected device stopped receiving input.");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
        var r = await c.NotifyValueAsync(Buffer(value), peer).AsTask(timeout.Token);
        if (r.Status != GattCommunicationStatus.Success) throw new InvalidOperationException($"Bluetooth input: {r.Status}");
        if (isKeyboard) keyboardState[id] = value;
        else pointerState[id] = [value[0], 0, 0, 0, 0]; // A read must never replay previous relative motion.
    }
    public void Dispose()
    {
        try { hid?.StopAdvertising(); }
        finally
        {
            try { battery?.StopAdvertising(); }
            finally { keyboard = pointer = null; hid = battery = null; suspended.Clear(); keyboardState.Clear(); pointerState.Clear(); leds.Clear(); }
        }
    }
}
