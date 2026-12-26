#import <AppKit/AppKit.h>
#import <CoreWLAN/CoreWLAN.h>
#import <Network/Network.h>
#import <ServiceManagement/ServiceManagement.h>
#import <SystemConfiguration/SystemConfiguration.h>
#include <net/if.h>
#include <net/route.h>
#include <sys/sysctl.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stddef.h>
#include <string.h>

// The UI host asks for Regular policy during initialization. This app is always an accessory.
@interface SWAccessoryApplication : NSApplication
@end
@implementation SWAccessoryApplication
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy {
    return [super setActivationPolicy:policy == NSApplicationActivationPolicyRegular
        ? NSApplicationActivationPolicyAccessory : policy];
}
@end

@interface SWStatusHost : NSObject
@property(strong) NSStatusItem *item;
@property(strong) id localMonitor;
@property(strong) id globalMonitor;
@property(nonatomic) uint64_t pending;
@property(nonatomic) BOOL shown;
@end

static SWStatusHost *host;
static _Atomic uint64_t workspaceFlags;
static _Atomic int64_t willSleepMs, didWakeMs;

@implementation SWStatusHost
- (void)toggle:(id)sender {
    (void)sender;
    self.pending |= 1;
}
- (void)outside:(NSEvent *)event {
    if (!self.shown) return;
    if (event.window == self.item.button.window) return;
    for (NSWindow *window in NSApp.windows) {
        if ([window.title isEqualToString:@"speedwidget-blood"] && window.visible
            && NSPointInRect(NSEvent.mouseLocation, window.frame)) return;
    }
    self.pending |= 2;
}
@end

uint64_t sw_prepare(void) {
    [SWAccessoryApplication sharedApplication];
    // App bundles with LSUIElement already have this policy; AppKit may report no transition.
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    return NSApp.activationPolicy == NSApplicationActivationPolicyAccessory ? 1 : 0;
}

uint64_t sw_status_install(void) {
    if (host) return 1;
    host = [SWStatusHost new];
    host.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    if (!host.item.button) { host = nil; return 0; }
    NSImage *image = [NSImage imageWithSystemSymbolName:@"gauge.with.dots.needle.67percent"
        accessibilityDescription:@"speedwidget-blood network monitor"];
    image.template = YES;
    host.item.button.image = image;
    if (!image) host.item.button.title = @"↕";
    host.item.button.toolTip = @"speedwidget-blood — click for network quality and history";
    host.item.button.target = host;
    host.item.button.action = @selector(toggle:);
    __weak SWStatusHost *weakHost = host;
    host.localMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:
        NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
        handler:^NSEvent *(NSEvent *event) {
            [weakHost outside:event];
            return event;
        }];
    host.globalMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:
        NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
        handler:^(NSEvent *event) { [weakHost outside:event]; }];
    return 1;
}

void sw_status_close(void) {
    if (host.localMonitor) [NSEvent removeMonitor:host.localMonitor];
    if (host.globalMonitor) [NSEvent removeMonitor:host.globalMonitor];
    if (host.item) [NSStatusBar.systemStatusBar removeStatusItem:host.item];
    host = nil;
}

uint64_t sw_status_events(void) {
    uint64_t pending = host.pending | atomic_exchange_explicit(&workspaceFlags, 0, memory_order_acq_rel);
    host.pending = 0;
    return pending;
}

uint64_t sw_workspace_times(int64_t *times, size_t count) {
    if (count < 2) return 0;
    times[0] = atomic_load_explicit(&willSleepMs, memory_order_acquire);
    times[1] = atomic_load_explicit(&didWakeMs, memory_order_acquire);
    return 2;
}

uint64_t sw_status_anchor(float w, float h, float *xy, size_t count) {
    if (!host.item.button.window || count < 2) return 0;
    NSRect button = [host.item.button.window convertRectToScreen:
        [host.item.button convertRect:host.item.button.bounds toView:nil]];
    NSRect screen = host.item.button.window.screen.visibleFrame;
    xy[0] = (float)MAX(NSMinX(screen) + 8, MIN(NSMidX(button) - w / 2,
        NSMaxX(screen) - w - 8));
    xy[1] = (float)MAX(NSMinY(screen) + 8, NSMinY(button) - h - 8);
    return 1;
}

void sw_status_visible(uint64_t shown) { host.shown = shown != 0; }
int64_t sw_activation_policy(void) { return (int64_t)NSApp.activationPolicy; }

static nw_path_monitor_t pathMonitor;
static nw_connection_t probe;
static NSString *interfaceName = @"?";
static NSString *interfaceKind = @"offline";
static NSString *lastError = @"";
static BOOL pathUp, metered;
static uint64_t pathGeneration;
static double probeResult = -1;
static id sleepObserver, wakeObserver;

static NSString *text_of(const uint8_t *bytes, size_t count) {
    return [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
}
static uint64_t copy_data(NSData *data, uint8_t *out, size_t capacity) {
    if (!data || data.length > capacity) return 0;
    if (data.length) memcpy(out, data.bytes, data.length);
    return data.length;
}

void sw_probe_cancel(void) {
    if (probe) {
        nw_connection_set_state_changed_handler(probe, NULL);
        nw_connection_cancel(probe);
        probe = nil;
    }
    probeResult = -1;
}

void sw_monitor_start(void) {
    if (pathMonitor) return;
    pathMonitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(pathMonitor, dispatch_get_main_queue());
    nw_path_monitor_set_update_handler(pathMonitor, ^(nw_path_t path) {
        pathUp = nw_path_get_status(path) == nw_path_status_satisfied;
        metered = nw_path_is_expensive(path) || nw_path_is_constrained(path);
        interfaceName = @"?";
        interfaceKind = @"offline";
        nw_path_enumerate_interfaces(path, ^bool(nw_interface_t interface) {
            interfaceName = @(nw_interface_get_name(interface));
            switch (nw_interface_get_type(interface)) {
                case nw_interface_type_wifi: interfaceKind = @"Wi-Fi"; break;
                case nw_interface_type_wired: interfaceKind = @"Ethernet"; break;
                case nw_interface_type_cellular: interfaceKind = @"Cellular"; break;
                default: interfaceKind = @"Other"; break;
            }
            return false;
        });
        pathGeneration++;
        sw_probe_cancel();
    });
    nw_path_monitor_start(pathMonitor);
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    sleepObserver = [center addObserverForName:NSWorkspaceWillSleepNotification object:nil
        queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            atomic_store_explicit(&willSleepMs, (int64_t)(NSDate.date.timeIntervalSince1970 * 1000.0), memory_order_release);
            atomic_fetch_or_explicit(&workspaceFlags, 4, memory_order_release);
        }];
    wakeObserver = [center addObserverForName:NSWorkspaceDidWakeNotification object:nil
        queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            atomic_store_explicit(&didWakeMs, (int64_t)(NSDate.date.timeIntervalSince1970 * 1000.0), memory_order_release);
            atomic_fetch_or_explicit(&workspaceFlags, 8, memory_order_release);
        }];
}

void sw_monitor_stop(void) {
    sw_probe_cancel();
    if (pathMonitor) {
        nw_path_monitor_set_update_handler(pathMonitor, ^(nw_path_t ignored) { (void)ignored; });
        nw_path_monitor_cancel(pathMonitor);
        pathMonitor = nil;
    }
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    if (sleepObserver) [center removeObserver:sleepObserver];
    if (wakeObserver) [center removeObserver:wakeObserver];
    sleepObserver = wakeObserver = nil;
}

// NET_RT_IFLIST2 carries if_data64; getifaddrs exposes wrapping 32-bit byte counters on macOS.
static BOOL sw_counters_snapshot(const uint8_t *bytes, size_t size, unsigned index, uint64_t *rx, uint64_t *tx) {
    size_t offset = 0;
    while (size - offset >= 4) {
        uint16_t length;
        memcpy(&length, bytes + offset, sizeof(length));
        if (length < 4 || length > size - offset) return NO;
        if (bytes[offset + 3] == RTM_IFINFO2 && length >= sizeof(struct if_msghdr2)) {
            struct if_msghdr2 message;
            memcpy(&message, bytes + offset, sizeof(message));
            if (message.ifm_index == index) {
                *rx = message.ifm_data.ifi_ibytes;
                *tx = message.ifm_data.ifi_obytes;
                return YES;
            }
        }
        offset += length;
    }
    return NO;
}

static BOOL sw_interface_counters(NSString *name, uint64_t *rx, uint64_t *tx) {
    unsigned index = if_nametoindex(name.UTF8String);
    if (!index) return NO;
    int mib[] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, (int)index};
    size_t size = 0;
    if (sysctl(mib, 6, NULL, &size, NULL, 0) != 0 || size == 0 || size > 1048576) return NO;
    uint8_t *bytes = malloc(size);
    if (!bytes) return NO;
    BOOL valid = NO;
    if (sysctl(mib, 6, bytes, &size, NULL, 0) == 0) valid = sw_counters_snapshot(bytes, size, index, rx, tx);
    free(bytes);
    return valid;
}

uint64_t sw_observe(uint8_t *json, size_t capacity) {
    @autoreleasepool {
        NSString *gateway = @"";
        SCDynamicStoreRef store = SCDynamicStoreCreate(NULL, CFSTR("speedwidget-blood"), NULL, NULL);
        for (NSString *family in @[@"IPv4", @"IPv6"]) {
            NSString *key = [@"State:/Network/Global/" stringByAppendingString:family];
            NSDictionary *route = store ? CFBridgingRelease(SCDynamicStoreCopyValue(store, (__bridge CFStringRef)key)) : nil;
            if ([route isKindOfClass:NSDictionary.class]
                && [route[@"PrimaryInterface"] isEqualToString:interfaceName]
                && [route[@"Router"] isKindOfClass:NSString.class]) {
                gateway = route[@"Router"];
                break;
            }
        }
        if (store) CFRelease(store);
        BOOL hotspot = [gateway hasPrefix:@"172.20.10."];
        NSString *label = pathUp ? (hotspot ? @"iPhone hotspot" : interfaceKind) : @"Offline";
        if (pathUp && gateway.length) label = [label stringByAppendingFormat:@" via %@", gateway];
        if (pathUp && metered) label = [label stringByAppendingString:@" · metered"];
        uint64_t rx = 0, tx = 0;
        BOOL valid = sw_interface_counters(interfaceName, &rx, &tx);
        NSMutableDictionary *result = [@{
            @"pathUp": @(pathUp), @"network": label,
            @"interface": interfaceName, @"kind": pathUp ? interfaceKind : @"offline",
            @"metered": @(metered), @"iPhoneHotspot": @(hotspot), @"gateway": gateway,
            @"rxBytes": @(rx), @"txBytes": @(tx), @"countersValid": @(valid),
            @"generation": @(pathGeneration)
        } mutableCopy];
        if ([interfaceKind isEqualToString:@"Wi-Fi"] && pathUp) {
            CWInterface *wifi = [CWWiFiClient.sharedWiFiClient interfaceWithName:interfaceName];
            if (wifi && wifi.rssiValue != 0) {
                NSString *band = @"Wi-Fi";
                switch (wifi.wlanChannel.channelBand) {
                    case kCWChannelBand2GHz: band = @"2.4 GHz"; break;
                    case kCWChannelBand5GHz: band = @"5 GHz"; break;
                    case kCWChannelBand6GHz: band = @"6 GHz"; break;
                    default: break;
                }
                result[@"wifi"] = @{@"rssiDbm": @(wifi.rssiValue), @"noiseDbm": @(wifi.noiseMeasurement),
                    @"linkMbps": @(wifi.transmitRate), @"channel": @(wifi.wlanChannel.channelNumber), @"band": band};
            }
        }
        return copy_data([NSJSONSerialization dataWithJSONObject:result options:0 error:NULL], json, capacity);
    }
}

uint64_t sw_probe_start(const uint8_t *hostBytes, size_t hostCount, const uint8_t *portBytes, size_t portCount) {
    if (probe) return 0;
    NSString *hostname = text_of(hostBytes, hostCount);
    NSString *port = text_of(portBytes, portCount);
    if (!hostname.length || !port.length || memchr(hostBytes, 0, hostCount) || memchr(portBytes, 0, portCount)) return 0;
    probeResult = -1;
    nw_endpoint_t endpoint = nw_endpoint_create_host(hostname.UTF8String, port.UTF8String);
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_connection_t connection = nw_connection_create(endpoint, parameters);
    if (!connection) return 0;
    probe = connection;
    double began = NSProcessInfo.processInfo.systemUptime;
    uint64_t generation = pathGeneration;
    nw_connection_set_queue(connection, dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
        (void)error;
        if (probe != connection || generation != pathGeneration) return;
        if (state == nw_connection_state_ready || state == nw_connection_state_failed || state == nw_connection_state_cancelled) {
            probeResult = state == nw_connection_state_ready
                ? MAX(0.0, (NSProcessInfo.processInfo.systemUptime - began) * 1000.0) : -2;
            nw_connection_set_state_changed_handler(connection, NULL);
            nw_connection_cancel(connection);
            probe = nil;
        }
    });
    nw_connection_start(connection);
    return 1;
}

double sw_probe_result(void) { return probeResult; }
uint64_t sw_path_generation(void) { return pathGeneration; }

int64_t sw_login_status(void) {
    if (![NSBundle.mainBundle.bundleURL.pathExtension isEqualToString:@"app"]) return -1;
    if (@available(macOS 13.0, *)) {
        SMAppServiceStatus status = SMAppService.mainAppService.status;
        if (status == SMAppServiceStatusEnabled) return 1;
        if (status == SMAppServiceStatusRequiresApproval) return 2;
        return 0;
    }
    return -1;
}

static BOOL sw_login_should_unregister(int64_t status) {
    return status == 1 || status == 2;
}

int64_t sw_login_toggle(void) {
    lastError = @"";
    if (@available(macOS 13.0, *)) {
        int64_t status = sw_login_status();
        if (status < 0) { lastError = @"Open at Login requires the built .app bundle."; return -1; }
        NSError *error = nil;
        BOOL ok = sw_login_should_unregister(status) ? [SMAppService.mainAppService unregisterAndReturnError:&error]
            : [SMAppService.mainAppService registerAndReturnError:&error];
        if (!ok) lastError = error.localizedDescription ?: @"Cannot change login item.";
        return sw_login_status();
    }
    lastError = @"Open at Login requires macOS 13 or later.";
    return -1;
}

uint64_t sw_last_error(uint8_t *out, size_t capacity) {
    return copy_data([lastError dataUsingEncoding:NSUTF8StringEncoding], out, capacity);
}
uint64_t sw_open_data(const uint8_t *bytes, size_t count) {
    NSString *path = text_of(bytes, count);
    return path.length && [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path isDirectory:YES]];
}
uint64_t sw_copy_text(const uint8_t *bytes, size_t count) {
    NSString *text = text_of(bytes, count);
    if (!text) return 0;
    [NSPasteboard.generalPasteboard clearContents];
    return [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString];
}
void sw_about(void) {
    [NSApp orderFrontStandardAboutPanelWithOptions:@{
        NSAboutPanelOptionApplicationName: @"speedwidget / Blood",
        NSAboutPanelOptionVersion: @"0.1.0",
        NSAboutPanelOptionCredits: [[NSAttributedString alloc] initWithString:
            @"Ruby terrain · native Blood menu-bar monitor\nManual Apple networkQuality tests. Local history. No tracking.\nInspired by speedwidget (MIT) and Blood native UI."]
    }];
}
