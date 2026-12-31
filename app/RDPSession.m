// RDPSession.m - standard RDP client bridge built on FreeRDP 2.x (libfreerdp2).
//
// Parts of the connection loop, pointer registration and paint callbacks are
// adapted from the FreeRDP iOS client (client/iOS, MPL 2.0,
// Copyright 2013 Thincast Technologies GmbH, Martin Fleisz, Dorian Johnson).

#import "RDPSession.h"

#import <UIKit/UIKit.h>

#import <freerdp/freerdp.h>
#import <freerdp/gdi/gdi.h>
#import <freerdp/channels/channels.h>
#import <freerdp/client/channels.h>
#import <freerdp/client/cmdline.h>
#import <freerdp/client/cliprdr.h>
#import <freerdp/client/disp.h>
#import <winpr/string.h>
#import <winpr/wlog.h>

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

// Debug log in the app's temp directory (ipadrdp.log for app events,
// freerdp.log for the FreeRDP log). Used to diagnose session and clipboard
// problems over SSH; the files are small and only written on real events.
static void rdp_log(const char *fmt, ...) {
    static char path[1024];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ipadrdp.log"];
        snprintf(path, sizeof(path), "%s", p.fileSystemRepresentation);
    });
    FILE *f = fopen(path, "a");
    if (!f)
        return;
    fprintf(f, "[%ld] ", (long)time(NULL));
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fputc('\n', f);
    fclose(f);
}

void IPadRDPDebugLog(NSString *message) {
    if (message)
        rdp_log("%s", message.UTF8String);
}

static void rdp_setup_logging(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *dir = NSTemporaryDirectory();
        wLog *root = WLog_GetRoot();
        if (!root)
            return;
        WLog_SetLogAppenderType(root, WLOG_APPENDER_FILE);
        wLogAppender *appender = WLog_GetLogAppender(root);
        if (appender) {
            WLog_ConfigureAppender(appender, "outputfilename", (void *)"freerdp.log");
            WLog_ConfigureAppender(appender, "outputfilepath", (void *)[dir fileSystemRepresentation]);
        }
        WLog_OpenAppender(root);
        WLog_SetLogLevel(root, WLOG_INFO);
        WLog_SetLogLevel(WLog_Get("com.freerdp.channels.cliprdr.client"), WLOG_DEBUG);
        WLog_SetLogLevel(WLog_Get("com.freerdp.core.channel"), WLOG_DEBUG);
    });
}

enum {
    RDP_EV_MOUSE = 1,
    RDP_EV_SCANCODE = 2,
    RDP_EV_UNICODE = 3,
    RDP_EV_CLIP_SEND = 4,
    RDP_EV_DISCONNECT = 5,
    RDP_EV_RESIZE = 6,
};

typedef struct rdp_input_event {
    uint32_t type;
    uint16_t a;
    uint16_t b;
    uint16_t c;
    uint16_t d;
} rdp_input_event;

typedef struct rdp_session_ctx {
    rdpContext _p;
    void *owner;                 // RDPSession *
    CGContextRef bitmapContext;  // view over gdi->primary_buffer
    int pipeProd;
    int pipeCons;
    CliprdrClientContext *cliprdr;
    DispClientContext *disp;
    volatile BOOL wantDisconnect;
    volatile BOOL renderPending;
    BOOL clipEnabled;
    BOOL acceptCert;
    pthread_mutex_t clipLock;
    char *localClipText;         // UTF-8, owned
} rdp_session_ctx;

#define SC(ctx) ((rdp_session_ctx *)(ctx))

static void rdp_rebuild_bitmap(rdpContext *context, BOOL notify);
static void rdp_handle_clip_send(rdp_session_ctx *sc);

#pragma mark - Clipboard channel (text only)

static UINT clip_server_capabilities(CliprdrClientContext *cc, const CLIPRDR_CAPABILITIES *caps) {
    (void)cc;
    (void)caps;
    return CHANNEL_RC_OK;
}

static UINT clip_monitor_ready(CliprdrClientContext *cc, const CLIPRDR_MONITOR_READY *mr) {
    (void)mr;
    CLIPRDR_GENERAL_CAPABILITY_SET gen;
    CLIPRDR_CAPABILITIES caps;
    memset(&gen, 0, sizeof(gen));
    memset(&caps, 0, sizeof(caps));
    gen.capabilitySetType = CB_CAPSTYPE_GENERAL;
    gen.capabilitySetLength = 12;
    gen.version = CB_CAPS_VERSION_2;
    gen.generalFlags = 0;
    caps.msgType = CB_CLIP_CAPS;
    caps.cCapabilitiesSets = 1;
    caps.capabilitySets = (CLIPRDR_CAPABILITY_SET *)&gen;
    UINT rc = cc->ClientCapabilities(cc, &caps);
    // A local clipboard text may have been queued before the channel was
    // ready (for example while connecting); offer it now.
    rdp_session_ctx *sc = cc->custom;
    BOOL hasLocal = NO;
    if (sc) {
        pthread_mutex_lock(&sc->clipLock);
        hasLocal = sc->localClipText != NULL;
        pthread_mutex_unlock(&sc->clipLock);
    }
    rdp_log("clip: MonitorReady caps rc=%u hasLocal=%d", rc, (int)hasLocal);
    if (rc == CHANNEL_RC_OK && hasLocal)
        rdp_handle_clip_send(sc);
    return rc;
}

static UINT clip_server_format_list_response(CliprdrClientContext *cc,
                                             const CLIPRDR_FORMAT_LIST_RESPONSE *resp) {
    (void)cc;
    (void)resp;
    return CHANNEL_RC_OK;
}

static UINT clip_server_format_list(CliprdrClientContext *cc, const CLIPRDR_FORMAT_LIST *list) {
    rdp_session_ctx *sc = cc->custom;
    if (!sc || !sc->clipEnabled)
        return CHANNEL_RC_OK;

    BOOL hasText = NO;
    for (UINT32 i = 0; i < list->numFormats; i++) {
        if (list->formats && list->formats[i].formatId == 13 /* CF_UNICODETEXT */) {
            hasText = YES;
            break;
        }
    }

    CLIPRDR_FORMAT_LIST_RESPONSE ack;
    memset(&ack, 0, sizeof(ack));
    ack.msgType = CB_FORMAT_LIST_RESPONSE;
    ack.msgFlags = CB_RESPONSE_OK;
    UINT rc = cc->ClientFormatListResponse(cc, &ack);

    if (hasText) {
        CLIPRDR_FORMAT_DATA_REQUEST req;
        memset(&req, 0, sizeof(req));
        req.msgType = CB_FORMAT_DATA_REQUEST;
        req.requestedFormatId = 13;
        rc = cc->ClientFormatDataRequest(cc, &req);
    }
    rdp_log("clip: ServerFormatList numFormats=%u hasText=%d rc=%u", list->numFormats,
            (int)hasText, rc);
    return rc;
}

static UINT clip_server_format_data_request(CliprdrClientContext *cc,
                                            const CLIPRDR_FORMAT_DATA_REQUEST *req) {
    rdp_session_ctx *sc = cc->custom;
    CLIPRDR_FORMAT_DATA_RESPONSE resp;
    memset(&resp, 0, sizeof(resp));
    resp.msgType = CB_FORMAT_DATA_RESPONSE;

    if (!sc || req->requestedFormatId != 13) {
        resp.msgFlags = CB_RESPONSE_FAIL;
        return cc->ClientFormatDataResponse(cc, &resp);
    }

    pthread_mutex_lock(&sc->clipLock);
    char *utf8 = sc->localClipText ? strdup(sc->localClipText) : NULL;
    pthread_mutex_unlock(&sc->clipLock);

    WCHAR *w = NULL;
    int wlen = 0;
    if (utf8) {
        wlen = ConvertToUnicode(CP_UTF8, 0, utf8, -1, &w, 0);
        free(utf8);
    }
    if (wlen <= 0 || !w) {
        rdp_log("clip: ServerFormatDataRequest fmt=%u fail (no local text)",
                req->requestedFormatId);
        resp.msgFlags = CB_RESPONSE_FAIL;
        free(w);
        return cc->ClientFormatDataResponse(cc, &resp);
    }

    UINT32 n = 0;
    while (w[n])
        n++;
    resp.msgFlags = CB_RESPONSE_OK;
    resp.dataLen = (n + 1) * sizeof(WCHAR);
    resp.requestedFormatData = (const BYTE *)w;
    UINT rc = cc->ClientFormatDataResponse(cc, &resp);
    rdp_log("clip: ServerFormatDataRequest fmt=%u chars=%u rc=%u", req->requestedFormatId, n, rc);
    free(w);
    return rc;
}

static UINT clip_server_format_data_response(CliprdrClientContext *cc,
                                             const CLIPRDR_FORMAT_DATA_RESPONSE *resp) {
    rdp_session_ctx *sc = cc->custom;
    if (!sc || !sc->clipEnabled)
        return CHANNEL_RC_OK;
    if (!(resp->msgFlags & CB_RESPONSE_OK) || resp->dataLen < 2 || !resp->requestedFormatData) {
        rdp_log("clip: FormatDataResponse not ok flags=0x%x len=%u", resp->msgFlags, resp->dataLen);
        return CHANNEL_RC_OK;
    }

    NSUInteger n = resp->dataLen / 2;
    NSString *text = [[NSString alloc] initWithBytes:resp->requestedFormatData
                                              length:n * 2
                                            encoding:NSUTF16LittleEndianStringEncoding];
    while (text.length > 0 && [text characterAtIndex:text.length - 1] == 0)
        text = [text substringToIndex:text.length - 1];
    rdp_log("clip: FormatDataResponse len=%u textLen=%lu", resp->dataLen, (unsigned long)text.length);
    if (text.length == 0)
        return CHANNEL_RC_OK;

    RDPSession *owner = (__bridge RDPSession *)sc->owner;
    dispatch_async(dispatch_get_main_queue(), ^{
        [owner.delegate session:owner didReceiveClipboardText:text];
    });
    return CHANNEL_RC_OK;
}

static void rdp_handle_resize(rdp_session_ctx *sc, int w, int h) {
    if (!sc->disp || !sc->disp->SendMonitorLayout) {
        rdp_log("disp: resize %dx%d skipped (disp=%d)", w, h, sc->disp != NULL);
        return;
    }
    DISPLAY_CONTROL_MONITOR_LAYOUT layout;
    memset(&layout, 0, sizeof(layout));
    layout.Flags = DISPLAY_CONTROL_MONITOR_PRIMARY;
    layout.Width = (UINT32)w;
    layout.Height = (UINT32)h;
    layout.Orientation = 0; // landscape
    layout.DesktopScaleFactor = 100;
    layout.DeviceScaleFactor = 100;
    layout.PhysicalWidth = (UINT32)(w / 75.0 * 25.4);
    layout.PhysicalHeight = (UINT32)(h / 75.0 * 25.4);
    UINT rc = sc->disp->SendMonitorLayout(sc->disp, 1, &layout);
    rdp_log("disp: resize %dx%d rc=%u", w, h, rc);
}

static void rdp_handle_clip_send(rdp_session_ctx *sc) {
    if (!sc->cliprdr || !sc->clipEnabled) {
        rdp_log("clip: send skipped (cliprdr=%d enabled=%d)", sc->cliprdr != NULL,
                (int)sc->clipEnabled);
        return;
    }

    CLIPRDR_FORMAT fmt;
    CLIPRDR_FORMAT_LIST list;
    memset(&fmt, 0, sizeof(fmt));
    memset(&list, 0, sizeof(list));
    fmt.formatId = 13; // CF_UNICODETEXT
    fmt.formatName = NULL;
    list.msgType = CB_FORMAT_LIST;
    list.numFormats = 1;
    list.formats = &fmt;
    UINT rc = sc->cliprdr->ClientFormatList(sc->cliprdr, &list);
    rdp_log("clip: ClientFormatList rc=%u", rc);
}

#pragma mark - FreeRDP callbacks

static void rdp_on_channel_connected(void *context, ChannelConnectedEventArgs *e) {
    rdp_session_ctx *sc = SC(context);
    if (!e || !e->name)
        return;
    rdp_log("channel connected: %s iface=%d clipEnabled=%d", e->name, e->pInterface != NULL,
            (int)sc->clipEnabled);
    if (strcmp(e->name, "cliprdr") == 0) {
        CliprdrClientContext *cc = (CliprdrClientContext *)e->pInterface;
        if (!cc)
            return;
        cc->custom = sc;
        cc->MonitorReady = clip_monitor_ready;
        cc->ServerCapabilities = clip_server_capabilities;
        cc->ServerFormatList = clip_server_format_list;
        cc->ServerFormatListResponse = clip_server_format_list_response;
        cc->ServerFormatDataRequest = clip_server_format_data_request;
        cc->ServerFormatDataResponse = clip_server_format_data_response;
        sc->cliprdr = cc;
    } else if (strcmp(e->name, "disp") == 0) {
        DispClientContext *dc = (DispClientContext *)e->pInterface;
        if (!dc)
            return;
        sc->disp = dc;
        rdp_log("disp: channel ready");
    }
}

static void rdp_on_channel_disconnected(void *context, ChannelDisconnectedEventArgs *e) {
    rdp_session_ctx *sc = SC(context);
    if (!e || !e->name)
        return;
    rdp_log("channel disconnected: %s", e->name);
    if (strcmp(e->name, "cliprdr") == 0)
        sc->cliprdr = NULL;
    else if (strcmp(e->name, "disp") == 0)
        sc->disp = NULL;
}

static BOOL rdp_pre_connect(freerdp *instance) {
    rdpSettings *settings = instance->settings;
    if (!settings)
        return FALSE;

    settings->AutoLogonEnabled = settings->Password && settings->Password[0];

    // Only these channels are linked into this build:
    //   static: cliprdr, drdynvc;  dynamic: rdpgfx, rdpei, ainput.
    // freerdp_client_load_addins() fails (ERRCONNECT_PRE_CONNECT_FAILED, 131073)
    // if any other addin (rdpsnd, rdpdr, audin, ...) is requested, so turn all
    // optional channels off here.
    // Remote desktop sound playback (rdpsnd channel, iOS AudioUnit backend).
    settings->AudioPlayback = TRUE;
    settings->AudioCapture = FALSE;
    settings->DeviceRedirection = FALSE;
    settings->RedirectDrives = FALSE;
    settings->RedirectHomeDrive = FALSE;
    settings->RedirectSerialPorts = FALSE;
    settings->RedirectSmartCards = FALSE;
    settings->RedirectPrinters = FALSE;
    settings->NetworkAutoDetect = FALSE;
    settings->SupportHeartbeatPdu = FALSE;
    settings->SupportMultitransport = FALSE;
    settings->SupportGraphicsPipeline = FALSE;
    settings->SupportEchoChannel = FALSE;
    settings->SupportSSHAgentChannel = FALSE;
    settings->SupportDisplayControl = TRUE;
    settings->SupportGeometryTracking = FALSE;
    settings->SupportVideoOptimized = FALSE;
    settings->MultiTouchInput = FALSE;
    settings->RemoteApplicationMode = FALSE;
    settings->LyncRdpMode = FALSE;
    settings->RemoteAssistanceMode = FALSE;
    settings->EncomspVirtualChannel = FALSE;
    settings->RemdeskVirtualChannel = FALSE;

    if (PubSub_SubscribeChannelConnected(instance->context->pubSub,
                                         rdp_on_channel_connected) != CHANNEL_RC_OK)
        return FALSE;
    if (PubSub_SubscribeChannelDisconnected(instance->context->pubSub,
                                            rdp_on_channel_disconnected) != CHANNEL_RC_OK)
        return FALSE;

    if (!freerdp_client_load_addins(instance->context->channels, instance->settings))
        return FALSE;

    return TRUE;
}

static BOOL rdp_Pointer_New(rdpContext *context, rdpPointer *pointer) {
    (void)context;
    (void)pointer;
    return TRUE;
}
static void rdp_Pointer_Free(rdpContext *context, rdpPointer *pointer) {
    (void)context;
    (void)pointer;
}
static BOOL rdp_Pointer_Set(rdpContext *context, const rdpPointer *pointer) {
    (void)pointer;
    return context != NULL;
}
static BOOL rdp_Pointer_SetPosition(rdpContext *context, UINT32 x, UINT32 y) {
    (void)x;
    (void)y;
    return context != NULL;
}
static BOOL rdp_Pointer_SetNull(rdpContext *context) {
    return context != NULL;
}
static BOOL rdp_Pointer_SetDefault(rdpContext *context) {
    return context != NULL;
}

static BOOL rdp_register_pointer(rdpGraphics *graphics) {
    rdpPointer pointer;
    if (!graphics)
        return FALSE;
    memset(&pointer, 0, sizeof(pointer));
    pointer.size = sizeof(pointer);
    pointer.New = rdp_Pointer_New;
    pointer.Free = rdp_Pointer_Free;
    pointer.Set = rdp_Pointer_Set;
    pointer.SetNull = rdp_Pointer_SetNull;
    pointer.SetDefault = rdp_Pointer_SetDefault;
    pointer.SetPosition = rdp_Pointer_SetPosition;
    graphics_register_pointer(graphics, &pointer);
    return TRUE;
}

static BOOL rdp_begin_paint(rdpContext *context) {
    context->gdi->primary->hdc->hwnd->invalid->null = TRUE;
    return TRUE;
}

static BOOL rdp_end_paint(rdpContext *context) {
    rdp_session_ctx *sc = SC(context);
    rdpGdi *gdi = context->gdi;
    if (!sc || !gdi || !gdi->primary)
        return TRUE;
    if (gdi->primary->hdc->hwnd->invalid->null)
        return TRUE;
    if (!sc->bitmapContext)
        return TRUE;
    if (sc->renderPending)
        return TRUE;

    sc->renderPending = YES;
    CGImageRef img = CGBitmapContextCreateImage(sc->bitmapContext);
    if (!img) {
        sc->renderPending = NO;
        return TRUE;
    }
    RDPSession *owner = (__bridge RDPSession *)sc->owner;
    dispatch_async(dispatch_get_main_queue(), ^{
        sc->renderPending = NO;
        [owner.delegate session:owner didRenderImage:img];
        CGImageRelease(img);
    });
    return TRUE;
}

static BOOL rdp_desktop_resize(rdpContext *context) {
    rdpGdi *gdi = context->gdi;
    rdpSettings *settings = context->settings;
    if (!gdi || !settings)
        return FALSE;
    if (!gdi_resize(gdi, settings->DesktopWidth, settings->DesktopHeight))
        return FALSE;
    rdp_rebuild_bitmap(context, YES);
    return TRUE;
}

static void rdp_rebuild_bitmap(rdpContext *context, BOOL notify) {
    rdp_session_ctx *sc = SC(context);
    rdpGdi *gdi = context->gdi;
    if (!sc || !gdi || !gdi->primary_buffer)
        return;
    if (sc->bitmapContext) {
        CGContextRelease(sc->bitmapContext);
        sc->bitmapContext = NULL;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    sc->bitmapContext = CGBitmapContextCreate(gdi->primary_buffer, gdi->width, gdi->height, 8,
                                              gdi->stride, cs,
                                              kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(cs);
    if (!sc->bitmapContext || !notify)
        return;

    CGImageRef img = CGBitmapContextCreateImage(sc->bitmapContext);
    if (!img)
        return;
    int width = gdi->width;
    int height = gdi->height;
    RDPSession *owner = (__bridge RDPSession *)sc->owner;
    dispatch_async(dispatch_get_main_queue(), ^{
        [owner.delegate session:owner didResizeToWidth:width height:height image:img];
        CGImageRelease(img);
    });
}

static BOOL rdp_post_connect(freerdp *instance) {
    if (!gdi_init(instance, PIXEL_FORMAT_BGRA32))
        return FALSE;
    if (!rdp_register_pointer(instance->context->graphics))
        return FALSE;
    instance->update->BeginPaint = rdp_begin_paint;
    instance->update->EndPaint = rdp_end_paint;
    instance->update->DesktopResize = rdp_desktop_resize;
    rdp_rebuild_bitmap(instance->context, YES);
    return TRUE;
}

static BOOL rdp_authenticate(freerdp *instance, char **username, char **password, char **domain) {
    (void)instance;
    (void)username;
    (void)password;
    (void)domain;
    // Credentials come from the bookmark (/u /p /d). Let the server decide.
    return TRUE;
}

static DWORD rdp_verify_certificate(freerdp *instance, const char *common_name,
                                    const char *subject, const char *issuer,
                                    const char *fingerprint, BOOL host_mismatch) {
    (void)common_name;
    (void)subject;
    (void)issuer;
    (void)fingerprint;
    (void)host_mismatch;
    rdp_session_ctx *sc = SC(instance->context);
    return (sc && sc->acceptCert) ? 1 : 0;
}

static DWORD rdp_verify_changed_certificate(freerdp *instance, const char *common_name,
                                            const char *subject, const char *issuer,
                                            const char *new_fingerprint, const char *old_subject,
                                            const char *old_issuer, const char *old_fingerprint) {
    (void)common_name;
    (void)subject;
    (void)issuer;
    (void)new_fingerprint;
    (void)old_subject;
    (void)old_issuer;
    (void)old_fingerprint;
    rdp_session_ctx *sc = SC(instance->context);
    return (sc && sc->acceptCert) ? 1 : 0;
}

static BOOL rdp_context_new(freerdp *instance, rdpContext *context) {
    rdp_session_ctx *sc = SC(context);
    if (!instance || !context)
        return FALSE;
    sc->pipeProd = -1;
    sc->pipeCons = -1;
    pthread_mutex_init(&sc->clipLock, NULL);
    instance->PreConnect = rdp_pre_connect;
    instance->PostConnect = rdp_post_connect;
    instance->Authenticate = rdp_authenticate;
    instance->VerifyCertificate = rdp_verify_certificate;
    instance->VerifyChangedCertificate = rdp_verify_changed_certificate;
    return TRUE;
}

static void rdp_context_free(freerdp *instance, rdpContext *context) {
    (void)instance;
    rdp_session_ctx *sc = SC(context);
    if (!sc)
        return;
    if (sc->pipeProd != -1) {
        close(sc->pipeProd);
        sc->pipeProd = -1;
    }
    if (sc->pipeCons != -1) {
        close(sc->pipeCons);
        sc->pipeCons = -1;
    }
    if (sc->localClipText) {
        free(sc->localClipText);
        sc->localClipText = NULL;
    }
    pthread_mutex_destroy(&sc->clipLock);
}

static int rdp_client_entry(RDP_CLIENT_ENTRY_POINTS *pEntryPoints) {
    ZeroMemory(pEntryPoints, sizeof(RDP_CLIENT_ENTRY_POINTS));
    pEntryPoints->Version = RDP_CLIENT_INTERFACE_VERSION;
    pEntryPoints->Size = sizeof(RDP_CLIENT_ENTRY_POINTS_V1);
    pEntryPoints->ContextSize = sizeof(rdp_session_ctx);
    pEntryPoints->ClientNew = rdp_context_new;
    pEntryPoints->ClientFree = rdp_context_free;
    return 0;
}

#pragma mark - Input event queue

static void rdp_post_event(rdp_session_ctx *sc, uint32_t type, uint16_t a, uint16_t b,
                           uint16_t c, uint16_t d) {
    if (!sc || sc->pipeProd == -1)
        return;
    rdp_input_event ev;
    memset(&ev, 0, sizeof(ev));
    ev.type = type;
    ev.a = a;
    ev.b = b;
    ev.c = c;
    ev.d = d;
    ssize_t r = write(sc->pipeProd, &ev, sizeof(ev));
    (void)r;
}

static void rdp_process_events(rdp_session_ctx *sc) {
    freerdp *instance = sc->_p.instance;
    for (;;) {
        rdp_input_event ev;
        ssize_t n = read(sc->pipeCons, &ev, sizeof(ev));
        if (n != (ssize_t)sizeof(ev))
            break;
        if (!instance || !instance->input)
            continue;
        switch (ev.type) {
            case RDP_EV_MOUSE:
                instance->input->MouseEvent(instance->input, ev.a, ev.b, ev.c);
                break;
            case RDP_EV_SCANCODE:
                instance->input->KeyboardEvent(instance->input, ev.a, ev.b);
                break;
            case RDP_EV_UNICODE:
                instance->input->UnicodeKeyboardEvent(instance->input, ev.a, ev.b);
                break;
            case RDP_EV_CLIP_SEND:
                rdp_log("event: clip send");
                rdp_handle_clip_send(sc);
                break;
            case RDP_EV_RESIZE:
                rdp_handle_resize(sc, ev.a, ev.b);
                break;
            case RDP_EV_DISCONNECT:
                sc->wantDisconnect = YES;
                return;
            default:
                break;
        }
    }
}

#pragma mark - RDPSession

@interface RDPSession () {
    freerdp *_instance;
    rdp_session_ctx *_sc;
}
@property (nonatomic, strong) Bookmark *bookmark;
@end

@implementation RDPSession

- (instancetype)initWithBookmark:(Bookmark *)bookmark screenSize:(CGSize)size {
    self = [super init];
    if (!self)
        return nil;

    rdp_setup_logging();
    signal(SIGPIPE, SIG_IGN);
    _bookmark = bookmark;
    rdp_log("session init: host=%s port=%ld clipboard=%d", bookmark.host.UTF8String ?: "",
            (long)bookmark.port, (int)bookmark.clipboardEnabled);

    RDP_CLIENT_ENTRY_POINTS ep;
    rdp_client_entry(&ep);
    rdpContext *ctx = freerdp_client_context_new(&ep);
    if (!ctx)
        return nil;

    _sc = SC(ctx);
    _instance = ctx->instance;
    _sc->owner = (__bridge void *)self;
    _sc->acceptCert = bookmark.acceptCertificate;
    _sc->clipEnabled = bookmark.clipboardEnabled;

    int fds[2];
    if (pipe(fds) == 0) {
        _sc->pipeCons = fds[0];
        _sc->pipeProd = fds[1];
        // Non-blocking read end: rdp_process_events() drains the queue and
        // returns instead of blocking the connection thread.
        fcntl(fds[0], F_SETFL, fcntl(fds[0], F_GETFL) | O_NONBLOCK);
        fcntl(fds[1], F_SETFL, fcntl(fds[1], F_GETFL) | O_NONBLOCK);
    }

    char *argv[64];
    int argc = 0;
    NSString *host = [bookmark.host stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *user = bookmark.username ?: @"";
    NSString *pass = bookmark.password ?: @"";
    NSString *dom = bookmark.domain ?: @"";
    NSInteger port = bookmark.port > 0 ? bookmark.port : 3389;

    argv[argc++] = strdup("iPadRDP");
    argv[argc++] = strdup("/gdi:sw");
    argv[argc++] = strdup("/bpp:32");
    argv[argc++] = strdup("/kbd:0x409");
    argv[argc++] = strdup(bookmark.clipboardEnabled ? "+clipboard" : "-clipboard");
    argv[argc++] = strdup([[@"/v:" stringByAppendingString:host] UTF8String]);
    argv[argc++] = strdup([[NSString stringWithFormat:@"/port:%ld", (long)port] UTF8String]);
    if (user.length > 0)
        argv[argc++] = strdup([[@"/u:" stringByAppendingString:user] UTF8String]);
    if (pass.length > 0)
        argv[argc++] = strdup([[@"/p:" stringByAppendingString:pass] UTF8String]);
    if (dom.length > 0)
        argv[argc++] = strdup([[@"/d:" stringByAppendingString:dom] UTF8String]);

    rdpSettings *settings = _instance->settings;
    int status = freerdp_client_settings_parse_command_line(settings, argc, argv, FALSE);
    for (int i = 0; i < argc; i++)
        free(argv[i]);

    if (status != 0) {
        freerdp_client_context_free(ctx);
        _instance = NULL;
        _sc = NULL;
        return nil;
    }

    int w = (int)size.width;
    int h = (int)size.height;
    if (w < 64 || h < 64) {
        w = 1024;
        h = 768;
    }
    settings->DesktopWidth = (UINT32)w;
    settings->DesktopHeight = (UINT32)h;

    return self;
}

- (void)dealloc {
    if (_instance && _instance->context)
        freerdp_client_context_free(_instance->context);
}

- (void)start {
    [NSThread detachNewThreadSelector:@selector(connectionMain) toTarget:self withObject:nil];
}

- (void)disconnect {
    if (!_sc)
        return;
    _sc->wantDisconnect = YES;
    rdp_post_event(_sc, RDP_EV_DISCONNECT, 0, 0, 0, 0);
}

- (void)sendMouseFlags:(uint16_t)flags x:(uint16_t)x y:(uint16_t)y {
    rdp_post_event(_sc, RDP_EV_MOUSE, flags, x, y, 0);
}

- (void)sendScancode:(uint16_t)code extended:(BOOL)extended down:(BOOL)down {
    uint16_t flags = (down ? 0 : 0x8000) | (extended ? 0x0100 : 0);
    rdp_post_event(_sc, RDP_EV_SCANCODE, flags, code, 0, 0);
}

- (void)sendUnicode:(uint16_t)ch down:(BOOL)down {
    uint16_t flags = down ? 0 : 0x8000;
    rdp_post_event(_sc, RDP_EV_UNICODE, flags, ch, 0, 0);
}

- (void)requestDesktopSizeWidth:(uint16_t)width height:(uint16_t)height {
    rdp_session_ctx *sc = _sc;
    if (!sc || width < 200 || height < 200)
        return;
    rdp_post_event(sc, RDP_EV_RESIZE, width, height, 0, 0);
}

- (void)sendClipboardText:(NSString *)text {
    rdp_session_ctx *sc = _sc;
    if (!sc || !text)
        return;
    const char *utf8 = text.UTF8String;
    if (!utf8)
        return;
    pthread_mutex_lock(&sc->clipLock);
    free(sc->localClipText);
    sc->localClipText = strdup(utf8);
    pthread_mutex_unlock(&sc->clipLock);
    rdp_log("clip: sendClipboardText len=%lu cliprdr=%d", (unsigned long)text.length,
            sc->cliprdr != NULL);
    rdp_post_event(sc, RDP_EV_CLIP_SEND, 0, 0, 0, 0);
}

- (void)connectionMain {
    @autoreleasepool {
        rdp_session_ctx *sc = _sc;
        freerdp *instance = _instance;
        if (!sc || !instance)
            return;

        rdpChannels *channels = instance->context->channels;
        BOOL connected = freerdp_connect(instance);
        rdp_log("connect result=%d cliprdr=%d", (int)connected, sc->cliprdr != NULL);

        if (!connected) {
            UINT32 code = freerdp_get_last_error(instance->context);
            const char *es = freerdp_get_last_error_string(code);
            NSString *msg = [NSString stringWithFormat:@"无法连接到 %@:%ld\n%@ (%u)",
                                                       _bookmark.host, (long)_bookmark.port,
                                                       es ? [NSString stringWithUTF8String:es] : @"连接失败",
                                                       (unsigned)code];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate session:self didFailWithMessage:msg];
            });
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate sessionDidConnect:self];
            });

            while (!freerdp_shall_disconnect(instance) && !sc->wantDisconnect) {
                @autoreleasepool {
                    void *rfds[32];
                    void *wfds[32];
                    int rcount = 0;
                    int wcount = 0;
                    memset(rfds, 0, sizeof(rfds));
                    memset(wfds, 0, sizeof(wfds));
                    if (!freerdp_get_fds(instance, rfds, &rcount, wfds, &wcount))
                        break;
                    if (!freerdp_channels_get_fds(channels, instance, rfds, &rcount, wfds, &wcount))
                        break;
                    if (rcount >= 32)
                        break;
                    rfds[rcount++] = (void *)(long)sc->pipeCons;

                    fd_set rs;
                    FD_ZERO(&rs);
                    int maxfd = 0;
                    for (int i = 0; i < rcount; i++) {
                        int fd = (int)(long)rfds[i];
                        if (fd > maxfd)
                            maxfd = fd;
                        FD_SET(fd, &rs);
                    }
                    if (maxfd <= 0)
                        break;

                    struct timeval tv;
                    tv.tv_sec = 1;
                    tv.tv_usec = 0;
                    int sel = select(maxfd + 1, &rs, NULL, NULL, &tv);
                    if (sel < 0) {
                        if (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)
                            continue;
                        break;
                    }
                    if (sel == 0)
                        continue;

                    if (FD_ISSET(sc->pipeCons, &rs))
                        rdp_process_events(sc);
                    if (!freerdp_check_fds(instance))
                        break;
                    if (!freerdp_channels_check_fds(channels, instance))
                        break;
                }
            }

            sc->cliprdr = NULL;
            sc->disp = NULL;
            if (sc->bitmapContext) {
                CGContextRelease(sc->bitmapContext);
                sc->bitmapContext = NULL;
            }
            freerdp_disconnect(instance);
            gdi_free(instance);
            cache_free(instance->context->cache);

            dispatch_async(dispatch_get_main_queue(), ^{
                [self.delegate sessionDidDisconnect:self message:@"连接已断开"];
            });
        }
    }
}

@end
