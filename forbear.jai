#module_parameters(JAVASCRIPT_ADAPTER := false, C_ABI := false);

Vector2 :: Math.Vector2;
Vector3 :: Math.Vector3;
Vector4 :: Math.Vector4;
operator + :: Math.operator +;
operator - :: Math.operator -;
operator * :: Math.operator *;
operator / :: Math.operator /;
operator == :: Math.operator ==;

#load "bindings.jai";

#scope_file

// TO-DO: Benchmark and improve the time with this enabled one every operating system, I am certain
// that we're leaving startup time on the table here. At the limit, we can also supress the time
// taken for graphics work by software rendering the first few frames while the graphics API gets
// setup.
EXIT_ON_FIRST_FRAME :: false;

#import "Basic";
#import "Flat_Pool";
#import "GL";
#import "Hash";
#import "Hash_Table";
#import "Memory";
#if OS != .WINDOWS {
    #import "POSIX";
    #import "Socket";
}
#import "String";
Math :: #import "Math";

min :: Math.min;
max :: Math.max;
FLOAT32_NAN :: Math.FLOAT32_NAN;
FLOAT64_NAN :: Math.FLOAT64_NAN;
FLOAT32_INFINITY :: Math.FLOAT32_INFINITY;
U16_MAX :: Math.U16_MAX;
U32_MAX :: Math.U32_MAX;
U64_MAX :: Math.U64_MAX;
floor :: Math.floor;
ceil :: Math.ceil;
abs :: Math.abs;
isnan :: Math.isnan;
make_vector2 :: Math.make_vector2;
make_vector4 :: Math.make_vector4;
isnan :: (value: Vector2) -> bool {
    return isnan(value.x) || isnan(value.y);
}

compile_shader :: (kind: GLenum, source: string) -> u32 {
    shader := glCreateShader(kind);
    data := source.data;
    length: GLint = xx source.count;
    glShaderSource(shader, 1, *data, *length);
    glCompileShader(shader);

    status: GLint;
    glGetShaderiv(shader, GL_COMPILE_STATUS, *status);
    if !status {
        log: [1024]u8;
        log_length: GLsizei;
        glGetShaderInfoLog(shader, log.count, *log_length, log.data);
        log_error("failed to compile shader: %\n", to_string(log.data, log_length));
        exit(-1);
    }
    return shader;
}

append_text :: (source: string, destination: *string, buffer: []u8) {
    is_control_character := source.count == 1 && (source[0] < 0x20 || source[0] == 0x7f);
    if !is_control_character {
        if destination.count + source.count <= buffer.count {
            memcpy(destination.data + destination.count, source.data, source.count);
            destination.count += source.count;
        } else {
            log_error(
                "trying to append to a buffered string of size %, which exceeds the buffer size %. dropping it entirely.",
                source.count,
                buffer.count
            );
        }
    }
}

is_high_surrogate :: (unit: u16) -> bool {
    return unit >= 0xD800 && unit <= 0xDBFF;
}
is_low_surrogate :: (unit: u16) -> bool {
    return unit >= 0xDC00 && unit <= 0xDFFF;
}
utf16_to_code_point :: (units: []u16, count: s32) -> u32 {
    assert(units.count >= 2);
    code_point: u32;
    if count == 1 && !is_high_surrogate(units[0]) && !is_low_surrogate(units[0]) {
        code_point = units[0];
    } else if count == 2 && is_high_surrogate(units[0]) && is_low_surrogate(units[1]) {
        code_point = 0x10000 + ((cast(u32) units[0] - 0xD800) << 10) + (units[1] - 0xDC00);
    }
    return code_point;
}
#if OS == .WINDOWS {
    key_from_virtual_key :: (vk: u32, scancode: u32) -> Key {
        state: [256]u8;
        GetKeyboardState(state.data);
        if !(state[VK_MENU] & 0x80) {
            state[VK_CONTROL] = 0;
            state[VK_LCONTROL] = 0;
            state[VK_RCONTROL] = 0;
        }
        units: [4]u16;
        count := ToUnicodeEx(
            vk,
            scancode,
            state.data,
            units.data,
            units.count,
            0x4,
            GetKeyboardLayout(0)
        );
        code_point := utf16_to_code_point(units, count);
        if code_point <= 0xFFFF {
            code_point = xx cast(u64) CharLowerW(xx cast(u64) code_point);
        }
        return xx code_point;
    }
} else #if OS == .MACOS {
    carbon :: #library,system "Carbon";
    core_foundation :: #library,system "CoreFoundation";
    TISCopyCurrentKeyboardLayoutInputSource :: () -> *void #foreign carbon;
    TISGetInputSourceProperty :: (source: *void, key: *void) -> *void #foreign carbon;
    kTISPropertyUnicodeKeyLayoutData: *void #elsewhere carbon;
    LMGetKbdType :: () -> u8 #foreign carbon;
    UCKeyTranslate :: (
        layout: *void,
        code: u16,
        action: u16,
        modifiers: u32,
        keyboard_type: u32,
        options: u32,
        dead_key_state: *u32,
        max_length: u64,
        length: *u64,
        characters: *u16
    ) -> s32 #foreign carbon;
    CFDataGetBytePtr :: (data: *void) -> *void #foreign core_foundation;
    CFRelease :: (object: *void) #foreign core_foundation;

    libobjc :: #library,system "libobjc";
    appkit :: #library,system,link_always "AppKit";
    foundation :: #library,system "Foundation";

    objc_msgSend :: () #foreign libobjc;
    objc_getClass :: (name: *u8) -> *void #foreign libobjc;
    objc_getProtocol :: (name: *u8) -> *void #foreign libobjc;
    objc_allocateClassPair :: (superclass: *void, name: *u8, extra_bytes: u64) -> *void #foreign libobjc;
    objc_registerClassPair :: (class: *void) #foreign libobjc;
    class_addMethod :: (class: *void, name: *void, imp: *void, types: *u8) -> bool #foreign libobjc;
    class_addProtocol :: (class: *void, protocol: *void) -> bool #foreign libobjc;
    class_addIvar :: (class: *void, name: *u8, size: u64, log2_alignment: u8, types: *u8) -> bool #foreign libobjc;
    class_getInstanceVariable :: (class: *void, name: *u8) -> *void #foreign libobjc;
    ivar_getOffset :: (ivar: *void) -> s64 #foreign libobjc;
    sel_registerName :: (name: *u8) -> *void #foreign libobjc;

    NSPasteboardTypeString: *void #elsewhere appkit;
    NSDefaultRunLoopMode: *void #elsewhere foundation;

    objc_send :: (receiver: *void, selector: *void) -> *void {
        send: (*void, *void) -> *void #c_call = xx objc_msgSend;
        return send(receiver, selector);
    }
    set_object :: (receiver: *void, selector: *void, object: *void) {
        send: (*void, *void, *void) #c_call = xx objc_msgSend;
        send(receiver, selector, object);
    }
    set_bool :: (receiver: *void, selector: *void, value: bool) {
        send: (*void, *void, bool) #c_call = xx objc_msgSend;
        send(receiver, selector, value);
    }
    get_u64 :: (receiver: *void, selector: *void) -> u64 {
        send: (*void, *void) -> u64 #c_call = xx objc_msgSend;
        return send(receiver, selector);
    }
    get_rect :: (receiver: *void, selector: *void) -> NSRect {
        send: (*void, *void) -> NSRect #c_call = xx objc_msgSend;
        return send(receiver, selector);
    }
    convert_rect :: (receiver: *void, selector: *void, rect: NSRect) -> NSRect {
        send: (*void, *void, NSRect) -> NSRect #c_call = xx objc_msgSend;
        return send(receiver, selector, rect);
    }
    init_string :: (receiver: *void, selector: *void, bytes: *u8, length: u64, encoding: u64) -> *void {
        send: (*void, *void, *u8, u64, u64) -> *void #c_call = xx objc_msgSend;
        return send(receiver, selector, bytes, length, encoding);
    }

    Selectors :: struct {
        IBeamCursor: *void;
        UTF8String: *void;
        acceptsFirstResponder: *void;
        activateIgnoringOtherApps_: *void;
        addItem_: *void;
        addTrackingArea_: *void;
        alloc: *void;
        applicationShouldTerminate_: *void;
        arrangeInFront_: *void;
        array: *void;
        arrayWithObject_: *void;
        arrowCursor: *void;
        attributedSubstringForProposedRange_actualRange_: *void;
        busyButClickableCursor: *void;
        buttonNumber: *void;
        center: *void;
        changeCount: *void;
        characterIndexForPoint_: *void;
        characters: *void;
        clearContents: *void;
        convertRectToBacking_: *void;
        crosshairCursor: *void;
        distantPast: *void;
        doCommandBySelector_: *void;
        doubleClickInterval: *void;
        drain: *void;
        finishLaunching: *void;
        flagsChanged_: *void;
        firstRectForCharacterRange_actualRange_: *void;
        flushBuffer: *void;
        frame: *void;
        frameResizeCursorFromPosition_inDirections_: *void;
        generalPasteboard: *void;
        getBytes_maxLength_usedLength_encoding_options_range_remainingRange_: *void;
        hasMarkedText: *void;
        hasPreciseScrollingDeltas: *void;
        hide_: *void;
        hideOtherApplications_: *void;
        init: *void;
        initWithAttributes_: *void;
        initWithBytes_length_encoding_: *void;
        initWithContentRect_styleMask_backing_defer_screen_: *void;
        initWithFormat_shareContext_: *void;
        initWithRect_options_owner_userInfo_: *void;
        initWithTitle_: *void;
        initWithTitle_action_keyEquivalent_: *void;
        insertText_replacementRange_: *void;
        interpretKeyEvents_: *void;
        isARepeat: *void;
        isKindOfClass_: *void;
        keyCode: *void;
        keyDown_: *void;
        keyUp_: *void;
        keyWindow: *void;
        isActive: *void;
        length: *void;
        locationInWindow: *void;
        mainScreen: *void;
        makeCurrentContext: *void;
        makeFirstResponder_: *void;
        makeKeyAndOrderFront_: *void;
        markedRange: *void;
        modifierFlags: *void;
        mouseDown_: *void;
        mouseDragged_: *void;
        mouseEntered_: *void;
        mouseExited_: *void;
        mouseMoved_: *void;
        mouseUp_: *void;
        nextEventMatchingMask_untilDate_inMode_dequeue_: *void;
        openHandCursor: *void;
        operationNotAllowedCursor: *void;
        orderFrontStandardAboutPanel_: *void;
        otherMouseDown_: *void;
        otherMouseDragged_: *void;
        otherMouseUp_: *void;
        performMiniaturize_: *void;
        performZoom_: *void;
        pointingHandCursor: *void;
        processInfo: *void;
        processName: *void;
        release: *void;
        resizeLeftRightCursor: *void;
        resizeUpDownCursor: *void;
        respondsToSelector_: *void;
        rightMouseDown_: *void;
        rightMouseDragged_: *void;
        rightMouseUp_: *void;
        scrollWheel_: *void;
        scrollingDeltaX: *void;
        scrollingDeltaY: *void;
        selectedRange: *void;
        separatorItem: *void;
        sendEvent_: *void;
        set: *void;
        setActivationPolicy_: *void;
        setContentMaxSize_: *void;
        setContentMinSize_: *void;
        setContentView_: *void;
        setDelegate_: *void;
        setKeyEquivalentModifierMask_: *void;
        setMainMenu_: *void;
        setMarkedText_selectedRange_replacementRange_: *void;
        setReleasedWhenClosed_: *void;
        setServicesMenu_: *void;
        setString_forType_: *void;
        setSubmenu_: *void;
        setTitle_: *void;
        setView_: *void;
        setWantsBestResolutionOpenGLSurface_: *void;
        setWindowsMenu_: *void;
        sharedApplication: *void;
        stringForType_: *void;
        terminate_: *void;
        type: *void;
        unhideAllApplications_: *void;
        unmarkText: *void;
        update: *void;
        validAttributesForMarkedText: *void;
        windowDidChangeBackingProperties_: *void;
        windowDidResignKey_: *void;
        windowDidResize_: *void;
        windowWillClose_: *void;
    }
    selectors: Selectors;

    Classes :: struct {
        NSApplication: *void;
        NSArray: *void;
        NSAttributedString: *void;
        NSAutoreleasePool: *void;
        NSCursor: *void;
        NSDate: *void;
        NSEvent: *void;
        NSMenu: *void;
        NSMenuItem: *void;
        NSObject: *void;
        NSOpenGLContext: *void;
        NSOpenGLPixelFormat: *void;
        NSPasteboard: *void;
        NSProcessInfo: *void;
        NSScreen: *void;
        NSString: *void;
        NSTrackingArea: *void;
        NSView: *void;
        NSWindow: *void;
    }
    classes: Classes;

    Protocols :: struct {
        NSTextInputClient: *void;
    };
    protocols: Protocols;

    NSPoint :: struct { x, y: float64; }
    NSSize :: struct { width, height: float64; }
    NSRect :: struct { origin: NSPoint; size: NSSize; }
    NSRange :: struct { location, length: u64; }
    NSNotFound :: 0x7FFF_FFFF_FFFF_FFFF;

    NSWindowStyleMaskTitled :: 1 << 0;
    NSWindowStyleMaskClosable :: 1 << 1;
    NSWindowStyleMaskMiniaturizable :: 1 << 2;
    NSWindowStyleMaskResizable :: 1 << 3;
    NSBackingStoreBuffered :: 2;
    NSApplicationActivationPolicyRegular :: 0;
    NSTerminateCancel :: 0;
    NSUTF8StringEncoding :: 4;
    NSEventMaskAny :: 0xFFFF_FFFF_FFFF_FFFF;
    NSEventTypeKeyUp :: 11;
    NSEventModifierFlagCapsLock :: 1 << 16;
    NSEventModifierFlagShift :: 1 << 17;
    NSEventModifierFlagOption :: 1 << 19;
    NSEventModifierFlagCommand :: 1 << 20;
    NSEventModifierFlagFunction :: 1 << 23;
    NSTrackingMouseEnteredAndExited :: 0x01;
    NSTrackingMouseMoved :: 0x02;
    NSTrackingActiveAlways :: 0x80;
    NSTrackingInVisibleRect :: 0x200;
    NSOpenGLPFADoubleBuffer :: 5;
    NSOpenGLPFAColorSize :: 8;
    NSOpenGLPFAAlphaSize :: 11;
    NSOpenGLPFAAccelerated :: 73;
    NSOpenGLPFAOpenGLProfile :: 99;
    NSOpenGLProfileVersion4_1Core :: 0x4100;

    window_delegate_forbear_window_offset: s64;
    view_forbear_window_offset: s64;
    event_context: *#Context;

    // Copied over from Carbon.framework/Frameworks/HIToolbox.framework/Headers/Events.h,
    // these are keycodes for keys that are independent of keyboard layout
    kVK_Return :: 0x24;
    kVK_Tab :: 0x30;
    kVK_Delete :: 0x33;
    kVK_Escape :: 0x35;
    kVK_Command :: 0x37;
    kVK_Shift :: 0x38;
    kVK_CapsLock :: 0x39;
    kVK_Option :: 0x3A;
    kVK_Control :: 0x3B;
    kVK_RightCommand :: 0x36;
    kVK_RightShift :: 0x3C;
    kVK_RightOption :: 0x3D;
    kVK_RightControl :: 0x3E;
    kVK_Function :: 0x3F;
    kVK_F17 :: 0x40;
    kVK_VolumeUp :: 0x48;
    kVK_VolumeDown :: 0x49;
    kVK_Mute :: 0x4A;
    kVK_F18 :: 0x4F;
    kVK_F19 :: 0x50;
    kVK_F20 :: 0x5A;
    kVK_F5 :: 0x60;
    kVK_F6 :: 0x61;
    kVK_F7 :: 0x62;
    kVK_F3 :: 0x63;
    kVK_F8 :: 0x64;
    kVK_F9 :: 0x65;
    kVK_F11 :: 0x67;
    kVK_F13 :: 0x69;
    kVK_F16 :: 0x6A;
    kVK_F14 :: 0x6B;
    kVK_F10 :: 0x6D;
    kVK_ContextualMenu :: 0x6E;
    kVK_F12 :: 0x6F;
    kVK_F15 :: 0x71;
    kVK_Help :: 0x72;
    kVK_Home :: 0x73;
    kVK_PageUp :: 0x74;
    kVK_ForwardDelete :: 0x75;
    kVK_F4 :: 0x76;
    kVK_End :: 0x77;
    kVK_F2 :: 0x78;
    kVK_PageDown :: 0x79;
    kVK_F1 :: 0x7A;
    kVK_LeftArrow :: 0x7B;
    kVK_RightArrow :: 0x7C;
    kVK_DownArrow :: 0x7D;
    kVK_UpArrow :: 0x7E;

    // In macOS there's no such thing as a virtual key, it's either the physical key or the logical key.
    // Carbon does call the physical key like it was virtual, though.
    key_from_key_code :: (code: u16) -> Key {
        key: Key;
        if code == {
            case kVK_Escape; key = .ESCAPE;
            case kVK_Return; key = .ENTER;
            case kVK_Tab; key = .TAB;
            case kVK_Delete; key = .BACKSPACE;
            case kVK_ForwardDelete; key = .DELETE;
            case kVK_LeftArrow; key = .ARROW_LEFT;
            case kVK_RightArrow; key = .ARROW_RIGHT;
            case kVK_UpArrow; key = .ARROW_UP;
            case kVK_DownArrow; key = .ARROW_DOWN;
            case kVK_Home; key = .HOME;
            case kVK_End; key = .END;
            case kVK_PageUp; key = .PAGE_UP;
            case kVK_PageDown; key = .PAGE_DOWN;
            case kVK_F1; key = .F1;
            case kVK_F2; key = .F2;
            case kVK_F3; key = .F3;
            case kVK_F4; key = .F4;
            case kVK_F5; key = .F5;
            case kVK_F6; key = .F6;
            case kVK_F7; key = .F7;
            case kVK_F8; key = .F8;
            case kVK_F9; key = .F9;
            case kVK_F10; key = .F10;
            case kVK_F11; key = .F11;
            case kVK_F12; key = .F12;
            case kVK_Shift; key = .SHIFT_LEFT;
            case kVK_RightShift; key = .SHIFT_RIGHT;
            case kVK_Control; key = .CONTROL_LEFT;
            case kVK_RightControl; key = .CONTROL_RIGHT;
            case kVK_Option; key = .ALT_LEFT;
            case kVK_RightOption; key = .ALT_RIGHT;
            case kVK_Command; key = .SUPER_LEFT;
            case kVK_RightCommand; key = .SUPER_RIGHT;
            case kVK_CapsLock; key = .CAPS_LOCK;
            case kVK_F13; key = .F13;
            case kVK_F14; key = .F14;
            case kVK_F15; key = .F15;
            case kVK_F16; key = .F16;
            case kVK_F17; key = .F17;
            case kVK_F18; key = .F18;
            case kVK_F19; key = .F19;
            case kVK_F20; key = .F20;
            case kVK_Function; key = .FUNCTION;
            case kVK_VolumeUp; key = .VOLUME_UP;
            case kVK_VolumeDown; key = .VOLUME_DOWN;
            case kVK_Mute; key = .VOLUME_MUTE;
            case kVK_ContextualMenu; key = .CONTEXT_MENU;
            case kVK_Help; key = .HELP;
        }
        if key == 0 {
            source := TISCopyCurrentKeyboardLayoutInputSource();
            defer CFRelease(source);
            layout := TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData);
            if layout {
                flags := get_u64(classes.NSEvent, selectors.modifierFlags);
                modifiers: u32 = xx ifx flags & NSEventModifierFlagShift then cast(u32)0x02 else 0;
                dead_key_state: u32;
                units: [4]u16;
                length: u64;
                UCKeyTranslate(
                    CFDataGetBytePtr(layout),
                    code,
                    0,
                    modifiers,
                    LMGetKbdType(),
                    1,
                    *dead_key_state,
                    xx units.count,
                    *length,
                    units.data
                );
                code_point := utf16_to_code_point(units, xx length);
                if     (code_point >= #char "A" && code_point <= #char "Z")
                    || (code_point >= 0xC0 && code_point <= 0xDE && code_point != 0xD7) {
                    code_point += 32;
                }
                key = xx code_point;
            }
        }
        return key;
    }
} else #if OS == .LINUX {
    libc :: #library,system "libc";
    libc_free :: (memory: *void) #foreign libc "free";

    key_text :: (state: *xkb_state, key_code: u32, utf8: []u8) -> string {
        text: string;
        if     xkb_state_mod_name_is_active(state, XKB_MOD_NAME_ALT.data, .XKB_STATE_MODS_EFFECTIVE) == 0
            && xkb_state_mod_name_is_active(state, XKB_MOD_NAME_LOGO.data, .XKB_STATE_MODS_EFFECTIVE) == 0 {
            length := xkb_state_key_get_utf8(state, key_code, utf8.data, xx utf8.count);
            if length < utf8.count {
                text = to_string(utf8.data, length);
            } else {
                log_error(
                    "we separated a % sized utf8 buffer for the key %, but it required length %. dropping it entirely.",
                    utf8.count,
                    key_code,
                    length
                );
            }
        }
        return text;
    }
    key_from_keysym :: (symbol: xkb_keysym_t) -> Key {
        key: Key;
        if symbol == {
            case XKB_KEY_Escape; key = .ESCAPE;
            case XKB_KEY_Return; #through;
            case XKB_KEY_KP_Enter; key = .ENTER;
            case XKB_KEY_Tab; #through;
            case XKB_KEY_ISO_Left_Tab; key = .TAB;
            case XKB_KEY_BackSpace; key = .BACKSPACE;
            case XKB_KEY_Delete; key = .DELETE;
            case XKB_KEY_Insert; key = .INSERT;
            case XKB_KEY_Left; key = .ARROW_LEFT;
            case XKB_KEY_Right; key = .ARROW_RIGHT;
            case XKB_KEY_Up; key = .ARROW_UP;
            case XKB_KEY_Down; key = .ARROW_DOWN;
            case XKB_KEY_Home; key = .HOME;
            case XKB_KEY_End; key = .END;
            case XKB_KEY_Page_Up; key = .PAGE_UP;
            case XKB_KEY_Page_Down; key = .PAGE_DOWN;
            case XKB_KEY_Shift_L; key = .SHIFT_LEFT;
            case XKB_KEY_Shift_R; key = .SHIFT_RIGHT;
            case XKB_KEY_Control_L; key = .CONTROL_LEFT;
            case XKB_KEY_Control_R; key = .CONTROL_RIGHT;
            case XKB_KEY_Alt_L; key = .ALT_LEFT;
            case XKB_KEY_Alt_R; key = .ALT_RIGHT;
            case XKB_KEY_Super_L; key = .SUPER_LEFT;
            case XKB_KEY_Super_R; key = .SUPER_RIGHT;
            case XKB_KEY_Caps_Lock; key = .CAPS_LOCK;
            case XKB_KEY_XF86Fn; key = .FUNCTION;
            case XKB_KEY_XF86AudioRaiseVolume; key = .VOLUME_UP;
            case XKB_KEY_XF86AudioLowerVolume; key = .VOLUME_DOWN;
            case XKB_KEY_XF86AudioMute; key = .VOLUME_MUTE;
            case XKB_KEY_Menu; key = .CONTEXT_MENU;
            case XKB_KEY_Help; key = .HELP;
            case;
                if symbol >= XKB_KEY_F1 && symbol <= XKB_KEY_F20 {
                    key = Key.F1 + cast(Key) (symbol - XKB_KEY_F1);
                } else {
                    key = xx xkb_keysym_to_utf32(xkb_keysym_to_lower(symbol));
                }
        }
        return key;
    }
}

#scope_export

#if JAVASCRIPT_ADAPTER == true {
    #load "./adapters/javascript/javascript.jai";
}

#if OS == .WINDOWS {
    #import "Windows";
    #import "Windows_Utf8";
    #import "Windows_Registry";
    #import "Unicode";
    user32 :: #library,system "user32";
    kernel32 :: #library,system "kernel32";

    AdjustWindowRectExForDpi :: (rect: *RECT,
        style: u32,
        menu: BOOL,
        extended_style: u32,
        dpi: u32
    ) -> BOOL #foreign user32;
    DiscardVirtualMemory :: (VirtualAddress: *void, Size: SIZE_T) -> DWORD #foreign kernel32;
    GetDpiForWindow :: (hwnd: HWND) -> u32 #foreign user32;
    GetWindowLongPtrW :: (hwnd: HWND, index: s32) -> s64 #foreign user32;
    SetProcessDpiAwarenessContext :: (value: HANDLE) -> BOOL #foreign user32;
    SetProcessWorkingSetSize :: (hProcess: HANDLE,
        dwMinimumWorkingSetSize: SIZE_T,
        dwMaximumWorkingSetSize: SIZE_T
    ) -> BOOL #foreign kernel32;
    TRACKMOUSEEVENT :: struct {
        cbSize: DWORD;
        dwFlags: DWORD;
        hwndTrack: HWND;
        dwHoverTime: DWORD;
    };
    TrackMouseEvent :: (lpEventTrack: *TRACKMOUSEEVENT) -> BOOL #foreign user32;
    ToUnicodeEx :: (wVirtKey: u32,
        wScanCode: u32,
        lpKeyState: *u8,
        pwszBuff: *u16,
        cchBuff: s32,
        wFlags: u32,
        dwhkl: *void
    ) -> s32 #foreign user32;
    GetKeyboardState :: (lpKeyState: *u8) -> BOOL #foreign user32;
    GetKeyboardLayout :: (idThread: DWORD) -> *void #foreign user32;
    GetDoubleClickTime :: () -> u32 #foreign user32;
    CharLowerW :: (lpsz: *u16) -> *u16 #foreign user32;
    MapVirtualKeyW :: (uCode: u32, uMapType: u32) -> u32 #foreign user32;
    SetTimer :: (
        hWnd: HWND,
        nIDEvent: u64,
        uElapse: u32,
        lpTimerFunc: *void
    ) -> u64 #foreign user32;
    KillTimer :: (hWnd: HWND, uIDEvent: u64) -> BOOL #foreign user32;
    WaitMessage :: () -> BOOL #foreign user32;
    IsIconic :: (hWnd: HWND) -> BOOL #foreign user32;
    GetMessageTime :: () -> s32 #foreign user32;
    GetClipboardSequenceNumber :: () -> DWORD #foreign user32;
    GlobalFree :: (hMem: HGLOBAL) -> HGLOBAL #foreign kernel32;

    MODAL_TAKEOVER_TIMER :: 1;

    MAPVK_VSC_TO_VK_EX :: 3;
    GWLP_USERDATA :: -21;
    TME_LEAVE :: 0x00000002;
    WM_MOUSELEAVE :: 0x02A3;
    WM_ENTERMENULOOP :: 0x0211;
    WM_EXITMENULOOP :: 0x0212;
    WM_CAPTURECHANGED :: 0x0215;

    Windows_GL_Backend :: struct {
        #if C_ABI {
            Message_Proc :: #type (data: *void,
                window: *Windows_GL_Window,
                hWnd: HWND,
                Msg: u32,
                wParam: WPARAM,
                lParam: LPARAM,
                handled: *bool) -> result: s64 #c_call;
        } else {
            Message_Proc :: #type (data: *void,
                window: *Windows_GL_Window,
                hWnd: HWND,
                Msg: u32,
                wParam: WPARAM,
                lParam: LPARAM) -> result: s64, handled: bool;
        }

        message: Message_Proc;
        message_data: *void;
        wndproc_context: *#Context;

        cursors: [CURSOR_COUNT]HCURSOR;

        #if C_ABI {
            Render_Proc :: #type (data: *void) #c_call;
        } else {
            Render_Proc :: #type (data: *void);
        }

        render: Render_Proc;
        render_data: *void;

        clipboard_sequence: DWORD;
        clipboard_text_buffer: string;
        clipboard_text: string;
    };
    init_backend :: (using backend: *Windows_GL_Backend) {
        wndproc_context = *context;

        timeBeginPeriod(1);
        DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 :: cast(HANDLE) -4;
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

        cursors[Cursor.DEFAULT] = LoadCursorW(null, xx IDC_ARROW);
        cursors[Cursor.TEXT] = LoadCursorW(null, xx IDC_IBEAM);
        cursors[Cursor.POINTER] = LoadCursorW(null, xx IDC_HAND);
        cursors[Cursor.WAIT] = LoadCursorW(null, xx IDC_WAIT);
        cursors[Cursor.PROGRESS] = LoadCursorW(null, xx IDC_APPSTARTING);
        cursors[Cursor.CROSSHAIR] = LoadCursorW(null, xx IDC_CROSS);
        cursors[Cursor.HELP] = LoadCursorW(null, xx IDC_HELP);
        cursors[Cursor.NOT_ALLOWED] = LoadCursorW(null, xx IDC_NO);
        cursors[Cursor.MOVE] = LoadCursorW(null, xx IDC_SIZEALL);
        cursors[Cursor.EW_RESIZE] = LoadCursorW(null, xx IDC_SIZEWE);
        cursors[Cursor.NS_RESIZE] = LoadCursorW(null, xx IDC_SIZENS);
        cursors[Cursor.NWSE_RESIZE] = LoadCursorW(null, xx IDC_SIZENWSE);
        cursors[Cursor.NESW_RESIZE] = LoadCursorW(null, xx IDC_SIZENESW);

        class: WNDCLASSEXW;
        class.cbSize = size_of(WNDCLASSEXW);
        class.style = CS_HREDRAW|CS_VREDRAW;
        class.lpfnWndProc = wndproc;
        class.hInstance = GetModuleHandleW(null);
        class.hIcon = LoadIconW(class.hInstance, cast(*u16) 2);
        class.hCursor = cursors[Cursor.DEFAULT];
        class.lpszClassName = utf8_to_wide("forbear",, temp);
        RegisterClassExW(*class);
    }
    wndproc :: (hwnd: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> s64 #c_call {
        result: s64;
        if message != WM_NCCREATE {
            window := cast(*Windows_GL_Window) GetWindowLongPtrW(hwnd, GWLP_USERDATA);
            if window != null {
                push_context window.backend.wndproc_context.* {
                    handled := false;
                    if window.backend.message != null {
                        #if C_ABI {
                            result = window.backend.message(window.backend.message_data,
                                window,
                                hwnd,
                                message,
                                wparam,
                                lparam,
                                *handled);
                        } else {
                            result, handled = window.backend.message(window.backend.message_data,
                                window,
                                hwnd,
                                message,
                                wparam,
                                lparam);
                        }
                    }
                    if !handled if message == {
                        case WM_CLOSE;
                            window.running = false;
                        case WM_SYSCOMMAND;
                            if (wparam & 0xFFF0) != SC_KEYMENU || lparam != 0 {
                                result = DefWindowProcW(hwnd, message, wparam, lparam);
                            }
                        case WM_SETCURSOR;
                            HTCLIENT :: 1;
                            if (lparam & 0xFFFF) == HTCLIENT {
                                SetCursor(window.backend.cursors[window.mouse_state.cursor]);
                                result = 1;
                            } else {
                                result = DefWindowProcW(hwnd, message, wparam, lparam);
                            }
                        case WM_GETMINMAXINFO;
                            MINMAXINFO :: struct {
                                ptReserved: POINT;
                                ptMaxSize: POINT;
                                ptMaxPosition: POINT;
                                ptMinTrackSize: POINT;
                                ptMaxTrackSize: POINT;
                            };
                            dpi := GetDpiForWindow(hwnd);
                            window.scale = dpi / 96.0;
                            min_max_info := cast(*MINMAXINFO) lparam;
                            frame: RECT;
                            AdjustWindowRectExForDpi(*frame, WS_OVERLAPPEDWINDOW, 0, 0, dpi);
                            if !isnan(window.min_width) min_max_info.ptMinTrackSize.x = xx (window.min_width * window.scale) + frame.right - frame.left;
                            if !isnan(window.min_height) min_max_info.ptMinTrackSize.y = xx (window.min_height * window.scale) + frame.bottom - frame.top;
                            if !isnan(window.max_width) min_max_info.ptMaxTrackSize.x = xx (window.max_width * window.scale) + frame.right - frame.left;
                            if !isnan(window.max_height) min_max_info.ptMaxTrackSize.y = xx (window.max_height * window.scale) + frame.bottom - frame.top;
                        case WM_SIZE;
                            if wparam != SIZE_MINIMIZED {
                                window.width = cast(float64)(lparam & 0xFFFF);
                                window.height = cast(float64)((lparam >> 16) & 0xFFFF);
                                if window.backend.render != null {
                                    window.backend.render(window.backend.render_data);
                                }
                            }
                        case WM_MOVE;
                            if window.backend.render != null {
                                window.backend.render(window.backend.render_data);
                            }
                        case WM_ENTERMENULOOP; #through;
                        case WM_ENTERSIZEMOVE;
                            SetTimer(hwnd, MODAL_TAKEOVER_TIMER, 1, null);
                        case WM_EXITMENULOOP; #through;
                        case WM_EXITSIZEMOVE;
                            KillTimer(hwnd, MODAL_TAKEOVER_TIMER);
                        case WM_TIMER;
                            if wparam == MODAL_TAKEOVER_TIMER && window.backend.render {
                                window.backend.render(window.backend.render_data);
                            }
                        case WM_MOUSEMOVE;
                            if window.mouse_state.inside == false {
                                window.mouse_state.inside = true;
                                track := TRACKMOUSEEVENT.{
                                    cbSize = size_of(TRACKMOUSEEVENT),
                                    dwFlags = TME_LEAVE,
                                    hwndTrack = hwnd,
                                };
                                TrackMouseEvent(*track);
                            }
                            window.mouse_state.position = Vector2.{
                                cast(float) cast,trunc(s16) (lparam & 0xFFFF),
                                cast(float) cast,trunc(s16) ((lparam >> 16) & 0xFFFF),
                            } / cast(float) window.scale;
                        case WM_MOUSEWHEEL;
                            wheel := cast,trunc(s16) ((wparam >> 16) & 0xFFFF);
                            window.mouse_state.precise_scrolling = wheel % 120 != 0;
                            MK_SHIFT :: 0x0004;
                            if wparam & MK_SHIFT {
                                window.mouse_state.scroll_delta.x -= (cast(float)wheel) / 120.0 * SCROLL_MULTIPLIER;
                            } else {
                                window.mouse_state.scroll_delta.y -= (cast(float)wheel) / 120.0 * SCROLL_MULTIPLIER;
                            }
                        case WM_MOUSEHWHEEL;
                            wheel := cast,trunc(s16) ((wparam >> 16) & 0xFFFF);
                            window.mouse_state.precise_scrolling = wheel % 120 != 0;
                            window.mouse_state.scroll_delta.x += (cast(float)wheel) / 120.0 * SCROLL_MULTIPLIER;
                        case WM_MOUSELEAVE;
                            window.mouse_state.inside = false;
                        case WM_KILLFOCUS;
                            memset(
                                window.keyboard_state.held.data,
                                0,
                                size_of(type_of(window.keyboard_state.held))
                            );
                        case WM_CAPTURECHANGED;
                            memset(
                                window.mouse_state.held.data,
                                0,
                                size_of(type_of(window.mouse_state.held))
                            );
                        case WM_LBUTTONDOWN; #through;
                        case WM_RBUTTONDOWN; #through;
                        case WM_MBUTTONDOWN; #through;
                        case WM_XBUTTONDOWN;
                            button: Mouse_Button = xx ((message - WM_LBUTTONDOWN) / 3);
                            if button == .BACK && ((wparam >> 16) & 0xFFFF) == 2 {
                                button = .FORWARD;
                            }
                            mouse_press(*window.mouse_state, button, Vector2.{
                                cast(float) cast,trunc(s16) (lparam & 0xFFFF),
                                cast(float) cast,trunc(s16) ((lparam >> 16) & 0xFFFF),
                            } / cast(float) window.scale);
                            SetCapture(hwnd);
                            if message == WM_XBUTTONDOWN {
                                result = 1;
                            }
                        case WM_LBUTTONUP; #through;
                        case WM_RBUTTONUP; #through;
                        case WM_MBUTTONUP; #through;
                        case WM_XBUTTONUP;
                            button: Mouse_Button = xx ((message - WM_LBUTTONUP) / 3);
                            if button == .BACK && ((wparam >> 16) & 0xFFFF) == 2 {
                                button = .FORWARD;
                            }
                            mouse_release(*window.mouse_state, button);
                            any_held := false;
                            for window.mouse_state.held {
                                if it {
                                    any_held = true;
                                    break;
                                }
                            }
                            if !any_held {
                                ReleaseCapture();
                            }
                            if message == WM_XBUTTONUP {
                                result = 1;
                            }
                        case WM_DPICHANGED;
                            window.scale = cast(float64) (wparam & 0xFFFF) / 96.0;
                            suggested := cast(*RECT) lparam;
                            SetWindowPos(hwnd, null, suggested.left, suggested.top,
                                suggested.right - suggested.left, suggested.bottom - suggested.top,
                                SWP_NOZORDER | SWP_NOACTIVATE);
                        case WM_SETTINGCHANGE;
                            if     lparam != 0
                                && wide_to_utf8(cast(*u16) lparam,, temp) == "ImmersiveColorSet" {
                                value: DWORD;
                                size: DWORD = size_of(DWORD);
                                status := RegGetValueA(
                                    HKEY_CURRENT_USER,
                                    "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize".data,
                                    "AppsUseLightTheme".data,
                                    RRF_RT_REG_DWORD,
                                    null,
                                    *value,
                                    *size
                                );
                                window.theme = ifx status == 0 && value == 0 then .DARK else .LIGHT;
                            }
                            result = DefWindowProcW(hwnd, message, wparam, lparam);
                        case WM_CHAR;
                            using window.keyboard_state;
                            unit := cast(u16) wparam;
                            code_point : u32;
                            if is_high_surrogate(unit) {
                                high_surrogate = unit;
                            } else if is_low_surrogate(unit) {
                                if is_high_surrogate(high_surrogate) {
                                    code_point = utf16_to_code_point(u16.[high_surrogate, unit], 2);
                                }
                                high_surrogate = 0;
                            } else {
                                code_point = unit;
                            }
                            if code_point != 0 {
                                bytes : [4]u8;
                                utf8 := string.{ data = bytes.data };
                                character_utf32_to_utf8(code_point, *utf8);
                                append_text(utf8, *window.text, window.text_buffer);
                            }
                        case WM_SYSCHAR;
                            // Text typed while Alt is held
                            if wparam == #char " " {
                                result = DefWindowProcW(hwnd, message, wparam, lparam);
                            }
                        case WM_SYSKEYDOWN; #through;
                        case WM_KEYDOWN;
                            using window.keyboard_state;
                            if wparam != VK_PROCESSKEY && wparam != VK_PACKET { // Ignores keys typed during an IME compose event
                                repeated := (lparam >> 30) & 1;
                                scancode := cast(u32) ((lparam >> 16) & 0xFF);
                                extended := (lparam >> 24) & 1;
                                index := scancode | (extended << 8);
                                altgr_control := false;



                                if wparam == VK_CONTROL && extended == 0 {
                                    next: MSG;
                                    altgr_control = PeekMessageW(*next, null, 0, 0, PM_NOREMOVE) != 0
                                                 && (   next.message == WM_KEYDOWN
                                                     || next.message == WM_SYSKEYDOWN)
                                                 && next.wParam == VK_MENU
                                                 && ((next.lParam >> 24) & 1) == 1
                                                 && next.time == GetMessageTime();
                                }
                                if altgr_control {
                                } else if repeated && held[index] != 0 {
                                    add_key_event(*events, .REPEATED, held[index]);
                                } else {
                                    key: Key = 0;
                                    if wparam == {
                                        case VK_ESCAPE; key = .ESCAPE;
                                        case VK_RETURN; key = .ENTER;
                                        case VK_TAB; key = .TAB;
                                        case VK_BACK; key = .BACKSPACE;
                                        case VK_DELETE; key = .DELETE;
                                        case VK_INSERT; key = .INSERT;
                                        case VK_LEFT; key = .ARROW_LEFT;
                                        case VK_RIGHT; key = .ARROW_RIGHT;
                                        case VK_UP; key = .ARROW_UP;
                                        case VK_DOWN; key = .ARROW_DOWN;
                                        case VK_HOME; key = .HOME;
                                        case VK_END; key = .END;
                                        case VK_PRIOR; key = .PAGE_UP;
                                        case VK_NEXT; key = .PAGE_DOWN;
                                        case VK_F1; key = .F1;
                                        case VK_F2; key = .F2;
                                        case VK_F3; key = .F3;
                                        case VK_F4; key = .F4;
                                        case VK_F5; key = .F5;
                                        case VK_F6; key = .F6;
                                        case VK_F7; key = .F7;
                                        case VK_F8; key = .F8;
                                        case VK_F9; key = .F9;
                                        case VK_F10; key = .F10;
                                        case VK_F11; key = .F11;
                                        case VK_F12; key = .F12;
                                        case VK_F13; key = .F13;
                                        case VK_F14; key = .F14;
                                        case VK_F15; key = .F15;
                                        case VK_F16; key = .F16;
                                        case VK_F17; key = .F17;
                                        case VK_F18; key = .F18;
                                        case VK_F19; key = .F19;
                                        case VK_F20; key = .F20;
                                        case VK_VOLUME_UP; key = .VOLUME_UP;
                                        case VK_VOLUME_DOWN; key = .VOLUME_DOWN;
                                        case VK_VOLUME_MUTE; key = .VOLUME_MUTE;
                                        case VK_APPS; key = .CONTEXT_MENU;
                                        case VK_HELP; key = .HELP;
                                        case VK_SHIFT; #through;
                                        case VK_CONTROL; #through;
                                        case VK_MENU;
                                            vk := MapVirtualKeyW(scancode | cast(u32) (ifx extended then 0xE000 else 0), MAPVK_VSC_TO_VK_EX);
                                            if vk == {
                                                case VK_LSHIFT; key = .SHIFT_LEFT;
                                                case VK_RSHIFT; key = .SHIFT_RIGHT;
                                                case VK_LCONTROL; key = .CONTROL_LEFT;
                                                case VK_RCONTROL; key = .CONTROL_RIGHT;
                                                case VK_LMENU; key = .ALT_LEFT;
                                                case VK_RMENU; key = .ALT_RIGHT;
                                            }
                                        case VK_LWIN; key = .SUPER_LEFT;
                                        case VK_RWIN; key = .SUPER_RIGHT;
                                        case VK_CAPITAL; key = .CAPS_LOCK;
                                        case;
                                            // The key could not be found, meaning it's not in the named ones, so we're going to write it as a character instead
                                            key = key_from_virtual_key(xx wparam, scancode);
                                    }
                                    if key != 0 {
                                        held[index] = key;
                                        add_key_event(*events, .PRESSED, key);
                                    }
                                    if     wparam == VK_SHIFT
                                        || wparam == VK_CONTROL
                                        || wparam == VK_MENU
                                        || wparam == VK_CAPITAL {
                                        update_held_keys_by_modifiers(
                                            window.backend,
                                            *window.keyboard_state
                                        );
                                    }
                                }
                            }
                            if message == WM_SYSKEYDOWN {
                                result = DefWindowProcW(hwnd, message, wparam, lparam);
                            }
                        case WM_KEYUP; #through;
                        case WM_SYSKEYUP;
                            using window.keyboard_state;
                            scancode := cast(u32) ((lparam >> 16) & 0xFF);
                            extended := cast(u32) ((lparam >> 24) & 1);
                            index := scancode | (extended << 8);
                            key := held[index];
                            if key != 0 {
                                add_key_event(*events, .RELEASED, key);
                                held[index] = 0;
                            }
                            if     wparam == VK_SHIFT
                                || wparam == VK_CONTROL
                                || wparam == VK_MENU
                                || wparam == VK_CAPITAL {
                                update_held_keys_by_modifiers(
                                    window.backend,
                                    *window.keyboard_state
                                );
                            }
                            if message == WM_SYSKEYUP {
                                result = DefWindowProcW(hwnd, message, wparam, lparam);
                            }
                        case;
                            result = DefWindowProcW(hwnd, message, wparam, lparam);
                    }
                }
            } else {
                result = DefWindowProcW(hwnd, message, wparam, lparam);
            }
        } else {
            // lpCreateParams is the first field of CREATESTRUCTW
            create_params := (cast(**void) lparam).*;
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, xx create_params);
            result = DefWindowProcW(hwnd, message, wparam, lparam);
        }
        return result;
    }
    update_backend :: (backend: *Backend) {
        backend.wndproc_context = *context;
        window := context.forbear.window;
        while true {
            message: MSG;
            while PeekMessageW(*message, null, 0, 0, PM_REMOVE) {
                TranslateMessage(*message);
                DispatchMessageW(*message);
            }
            if !window.running || !IsIconic(window.hwnd) {
                break;
            }
            WaitMessage();
        }

        sequence := GetClipboardSequenceNumber();
        if sequence != backend.clipboard_sequence && OpenClipboard(window.hwnd) {
            defer CloseClipboard();
            backend.clipboard_sequence = sequence;
            backend.clipboard_text.count = 0;

            handle := GetClipboardData(CF_UNICODETEXT);
            wide := cast(*u16) GlobalLock(handle);
            if wide {
                defer GlobalUnlock(handle);
                // With -1, the count includes the null terminator
                count := WideCharToMultiByte(CP_UTF8, 0, wide, -1, null, 0, null, null);
                if count + 1 > backend.clipboard_text_buffer.count {
                    backend.clipboard_text_buffer.data = realloc(
                        backend.clipboard_text_buffer.data,
                        count,
                        backend.clipboard_text_buffer.count,,
                        context.forbear.parent_allocator
                    );
                    backend.clipboard_text_buffer.count = count;
                }
                WideCharToMultiByte(
                    CP_UTF8,
                    0,
                    wide,
                    -1,
                    backend.clipboard_text_buffer.data,
                    count,
                    null,
                    null
                );
                backend.clipboard_text = .{ count - 1, backend.clipboard_text_buffer.data };
            }
        }
    }

    Windows_GL_Window :: struct {
        hwnd: HWND;
        hdc: HDC;
        backend: *Windows_GL_Backend;

        width: float64;
        height: float64;
        min_width: float64 = FLOAT64_NAN;
        min_height: float64 = FLOAT64_NAN;
        max_width: float64 = FLOAT64_NAN;
        max_height: float64 = FLOAT64_NAN;
        scale: float64;
        theme: Preferred_Theme;

        text_buffer: [256]u8;
        text: string;

        keyboard_state: Keyboard_State;
        mouse_state: Mouse_State;

        running := true;
    };
    init_window :: (
        backend: *Windows_GL_Backend,
        window: *Windows_GL_Window,
        width: float64,
        height: float64,
        title: string,
        min_width := FLOAT64_NAN,
        min_height := FLOAT64_NAN,
        max_width := FLOAT64_NAN,
        max_height := FLOAT64_NAN,
    ) {
        window.text.data = window.text_buffer.data;
        window.backend = backend;
        value: DWORD;
        size: DWORD = size_of(DWORD);
        {
            status := RegGetValueA(
                HKEY_CURRENT_USER,
                "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize".data,
                "AppsUseLightTheme".data,
                RRF_RT_REG_DWORD,
                null,
                *value,
                *size
            );
            window.theme = ifx status == 0 && value == 0 then .DARK else .LIGHT;
        }
        init_keyboard_state(*window.keyboard_state);

        style :: WS_OVERLAPPEDWINDOW | WS_VISIBLE;
        window.hwnd = CreateWindowExW(
            0,
            utf8_to_wide("forbear",, temp),
            utf8_to_wide(title,, temp),
            style,
            CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT,
            null, null, GetModuleHandleW(null), window
        );

        dpi := GetDpiForWindow(window.hwnd);
        window.scale = dpi / 96.0;
        rectangle := RECT.{ right = xx (width * window.scale), bottom = xx (height * window.scale) };
        AdjustWindowRectExForDpi(*rectangle, style, 0, 0, dpi);
        SetWindowPos(window.hwnd, null, 0, 0, rectangle.right - rectangle.left, rectangle.bottom - rectangle.top, SWP_NOMOVE | SWP_NOZORDER);

        _, window.hdc = wgl_create_context(window.hwnd, null, 3, 3, wanted_msaa = 0);
        gl_load(*gl);
        if gl.wglSwapIntervalEXT {
            gl.wglSwapIntervalEXT(1);
        }

        client: RECT;
        GetClientRect(window.hwnd, *client);
        window.width = xx client.right;
        window.height = xx client.bottom;
        window.min_width = min_width;
        window.min_height = min_height;
        window.max_width = max_width;
        window.max_height = max_height;
    }

    Backend :: Windows_GL_Backend;
    Window :: Windows_GL_Window;
} else #if OS == .MACOS {
    // TO-DO(long-term): Ensure support for non-ARM Macs.
    #import "Process";
    #import "File";
    #import "File_Utilities";

    MacOS_GL_Window :: struct {
        width: float64;
        height: float64;
        scale: float64;
        theme: Preferred_Theme;

        ns_window: *void;
        view: *void;

        text_buffer: [256]u8;
        text: string;

        keyboard_state: Keyboard_State;
        mouse_state: Mouse_State;

        running := true;
    };
    init_window :: (
        backend: *MacOS_GL_Backend,
        window: *MacOS_GL_Window,
        width: float64,
        height: float64,
        title: string,
        min_width := FLOAT64_NAN,
        min_height := FLOAT64_NAN,
        max_width := FLOAT64_NAN,
        max_height := FLOAT64_NAN
    ) {
        rectangle := NSRect.{ size = .{ width = width, height = height } };
        window.theme = .LIGHT;

        backend.pasteboard = objc_send(classes.NSPasteboard, selectors.generalPasteboard);
        init_with_content_rect: (
            *void,
            *void,
            NSRect,
            u64,
            u64,
            bool,
            *void
        ) -> *void #c_call = xx objc_msgSend;
        window.ns_window = init_with_content_rect(
            objc_send(classes.NSWindow, selectors.alloc),
            // We don't use initWithContentRect:styleMask:backing:defer: because it picks the
            // primary screen (monitor), which might not be the active screen.
            selectors.initWithContentRect_styleMask_backing_defer_screen_,
            rectangle,
              NSWindowStyleMaskTitled
            | NSWindowStyleMaskClosable
            | NSWindowStyleMaskMiniaturizable
            | NSWindowStyleMaskResizable,
            NSBackingStoreBuffered,
            false,
            objc_send(classes.NSScreen, selectors.mainScreen)
        );

        delegate := objc_send(objc_send(backend.window_delegate_class, selectors.alloc), selectors.init);
        (cast(**MacOS_GL_Window) (cast(*u8) delegate + window_delegate_forbear_window_offset)).* = window;
        set_object(window.ns_window, selectors.setDelegate_, delegate);

        set_bool(window.ns_window, selectors.setReleasedWhenClosed_, false);
        set_size: (*void, *void, NSSize) #c_call = xx objc_msgSend;
        set_size(window.ns_window, selectors.setContentMinSize_, .{
            width = ifx isnan(min_width) then 0 else min_width,
            height = ifx isnan(min_height) then 0 else min_height,
        });
        set_size(window.ns_window, selectors.setContentMaxSize_, .{
            width = ifx isnan(max_width) then Math.FLOAT32_MAX else max_width,
            height = ifx isnan(max_height) then Math.FLOAT32_MAX else max_height,
        });
        ns_title := init_string(
            objc_send(classes.NSString, selectors.alloc),
            selectors.initWithBytes_length_encoding_,
            title.data,
            xx title.count,
            NSUTF8StringEncoding
        );
        set_object(window.ns_window, selectors.setTitle_, ns_title);
        objc_send(ns_title, selectors.release);
        objc_send(window.ns_window, selectors.center);
        set_object(window.ns_window, selectors.makeKeyAndOrderFront_, null);

        window.view = objc_send(objc_send(backend.view_class, selectors.alloc), selectors.init);
        (cast(**MacOS_GL_Window) (cast(*u8) window.view + view_forbear_window_offset)).* = window;
        set_object(window.ns_window, selectors.setContentView_, window.view);
        set_object(window.ns_window, selectors.makeFirstResponder_, window.view);
        objc_send(window.view, selectors.release);
        init_tracking_area: (*void, *void, NSRect, u64, *void, *void) -> *void #c_call = xx objc_msgSend;
        tracking_area := init_tracking_area(
            objc_send(classes.NSTrackingArea, selectors.alloc),
            selectors.initWithRect_options_owner_userInfo_,
            .{},
              NSTrackingMouseEnteredAndExited
            | NSTrackingMouseMoved
            | NSTrackingActiveAlways
            | NSTrackingInVisibleRect,
            window.view,
            null
        );
        set_object(window.view, selectors.addTrackingArea_, tracking_area);
        objc_send(tracking_area, selectors.release);
        set_bool(window.view, selectors.setWantsBestResolutionOpenGLSurface_, true);
        set_object(backend.gl_context, selectors.setView_, window.view);
        backend.attached_view = window.view;

        frame := get_rect(window.view, selectors.frame);
        backing := convert_rect(window.view, selectors.convertRectToBacking_, frame);
        window.width = backing.size.width;
        window.height = backing.size.height;
        window.scale = backing.size.width / frame.size.width;

        window.text.data = window.text_buffer.data;

        init_keyboard_state(*window.keyboard_state);
    }

    MacOS_GL_Backend :: struct {
        #if C_ABI {
            Render_Proc :: #type (data: *void) #c_call;
        } else {
            Render_Proc :: #type (data: *void);
        }

        render: Render_Proc;
        render_data: *void;

        cursors: [CURSOR_COUNT]*void;

        app: *void;
        window_delegate_class: *void;
        view_class: *void;
        pixel_format: *void;
        gl_context: *void;

        pasteboard: *void;
        clipboard_change_count: s64 = -1;
        clipboard_text_buffer: string;
        clipboard_text: string;

        attached_view: *void;
    };
    // The application_name is used for the default menu that is shown for every forbear macOS
    // program.
    init_backend :: (backend: *MacOS_GL_Backend, application_name: string) {
        using backend;

        #insert -> string {
            builder: String_Builder;
            init_string_builder(*builder);

            selectors_type_info: Type_Info_Struct = type_info(Selectors);
            for member: selectors_type_info.members {
                name := copy_temporary_string(member.name);
                for 0..name.count - 1 if name[it] == #char "_" name[it] = #char ":";
                print_to_builder(
                    *builder,
                    "(cast(**void) (cast(*u8) *selectors + %)).* = sel_registerName(\"%\".data);",
                    member.offset_in_bytes,
                    name,
                );
            }
            reset_temporary_storage();
            classes_type_info: Type_Info_Struct = type_info(Classes);
            for member: classes_type_info.members {
                print_to_builder(
                    *builder,
                    "(cast(**void) (cast(*u8) *classes + %)).* = objc_getClass(\"%\".data);",
                    member.offset_in_bytes,
                    member.name,
                );

            }
            reset_temporary_storage();
            protocols_type_info: Type_Info_Struct = type_info(Protocols);
            for member: protocols_type_info.members {
                print_to_builder(
                    *builder,
                    "(cast(**void) (cast(*u8) *protocols + %)).* = objc_getProtocol(\"%\".data);",
                    member.offset_in_bytes,
                    member.name,
                );
            }
            return builder_to_string(*builder);
        };

        app = objc_send(classes.NSApplication, selectors.sharedApplication);

        NSCursor := classes.NSCursor;
        cursors[Cursor.DEFAULT] = objc_send(NSCursor, selectors.arrowCursor);
        cursors[Cursor.TEXT] = objc_send(NSCursor, selectors.IBeamCursor);
        cursors[Cursor.POINTER] = objc_send(NSCursor, selectors.pointingHandCursor);
        cursors[Cursor.NOT_ALLOWED] = objc_send(NSCursor, selectors.operationNotAllowedCursor);
        cursors[Cursor.MOVE] = objc_send(NSCursor, selectors.openHandCursor);
        cursors[Cursor.EW_RESIZE] = objc_send(NSCursor, selectors.resizeLeftRightCursor);
        cursors[Cursor.NS_RESIZE] = objc_send(NSCursor, selectors.resizeUpDownCursor);
        cursors[Cursor.CROSSHAIR] = objc_send(NSCursor, selectors.crosshairCursor);

        cursors[Cursor.WAIT] = cursors[Cursor.DEFAULT];
        cursors[Cursor.PROGRESS] = cursors[Cursor.DEFAULT];
        cursors[Cursor.HELP] = cursors[Cursor.DEFAULT];
        responds: (*void, *void, *void) -> bool #c_call = xx objc_msgSend;
        if responds(NSCursor, selectors.respondsToSelector_, selectors.busyButClickableCursor) {
            cursors[Cursor.WAIT] = objc_send(NSCursor, selectors.busyButClickableCursor);
            cursors[Cursor.PROGRESS] = cursors[Cursor.WAIT];
        }
        help_cursor := sel_registerName("_helpCursor");
        if responds(NSCursor, selectors.respondsToSelector_, help_cursor) {
            cursors[Cursor.HELP] = objc_send(NSCursor, help_cursor);
        }

        frame_resize: (*void, *void, u64, u64) -> *void #c_call = xx objc_msgSend;
        cursors[Cursor.NWSE_RESIZE] = frame_resize(NSCursor, selectors.frameResizeCursorFromPosition_inDirections_, 1 | 2, 3);
        cursors[Cursor.NESW_RESIZE] = frame_resize(NSCursor, selectors.frameResizeCursorFromPosition_inDirections_, 1 | 8, 3);

        set_policy: (*void, *void, s64) -> bool #c_call = xx objc_msgSend;

        set_policy(app, selectors.setActivationPolicy_, NSApplicationActivationPolicyRegular);

        alloc_ns_string :: (text: string) -> *void {
            return init_string(
                objc_send(classes.NSString, selectors.alloc),
                selectors.initWithBytes_length_encoding_,
                text.data,
                xx text.count,
                NSUTF8StringEncoding
            );
        }
        alloc_ns_menu :: (title: string) -> *void {
            ns_title := alloc_ns_string(title);
            defer objc_send(ns_title, selectors.release);
            init_menu: (*void, *void, *void) -> *void #c_call = xx objc_msgSend;
            return init_menu(objc_send(classes.NSMenu, selectors.alloc), selectors.initWithTitle_, ns_title);
        }
        alloc_add_menu_item :: (menu: *void, title: string, action: *void, key: string) -> *void {
            ns_title := alloc_ns_string(title);
            defer objc_send(ns_title, selectors.release);
            ns_key := alloc_ns_string(key);
            defer objc_send(ns_key, selectors.release);
            init_item: (*void, *void, *void, *void, *void) -> *void #c_call = xx objc_msgSend;
            item := init_item(
                objc_send(classes.NSMenuItem, selectors.alloc),
                selectors.initWithTitle_action_keyEquivalent_,
                ns_title,
                action,
                ns_key
            );
            set_object(menu, selectors.addItem_, item);
            objc_send(item, selectors.release);
            return item;
        }

        main_menu := alloc_ns_menu("");

        app_menu := alloc_ns_menu("");
        set_object(alloc_add_menu_item(main_menu, "", null, ""), selectors.setSubmenu_, app_menu);
        alloc_add_menu_item(app_menu, tprint("About %", application_name), selectors.orderFrontStandardAboutPanel_, "");
        set_object(app_menu, selectors.addItem_, objc_send(classes.NSMenuItem, selectors.separatorItem));
        services_menu := alloc_ns_menu("Services");
        set_object(alloc_add_menu_item(app_menu, "Services", null, ""), selectors.setSubmenu_, services_menu);
        set_object(app, selectors.setServicesMenu_, services_menu);
        set_object(app_menu, selectors.addItem_, objc_send(classes.NSMenuItem, selectors.separatorItem));
        alloc_add_menu_item(app_menu, tprint("Hide %", application_name), selectors.hide_, "h");
        set_mask: (*void, *void, u64) #c_call = xx objc_msgSend;
        set_mask(
            alloc_add_menu_item(app_menu, "Hide Others", selectors.hideOtherApplications_, "h"),
            selectors.setKeyEquivalentModifierMask_,
            NSEventModifierFlagOption | NSEventModifierFlagCommand
        );
        alloc_add_menu_item(app_menu, "Show All", selectors.unhideAllApplications_, "");
        set_object(app_menu, selectors.addItem_, objc_send(classes.NSMenuItem, selectors.separatorItem));
        alloc_add_menu_item(app_menu, tprint("Quit %", application_name), selectors.terminate_, "q");

        window_menu := alloc_ns_menu("Window");
        set_object(alloc_add_menu_item(main_menu, "", null, ""), selectors.setSubmenu_, window_menu);
        alloc_add_menu_item(window_menu, "Minimize", selectors.performMiniaturize_, "m");
        alloc_add_menu_item(window_menu, "Zoom", selectors.performZoom_, "");
        set_object(window_menu, selectors.addItem_, objc_send(classes.NSMenuItem, selectors.separatorItem));
        alloc_add_menu_item(window_menu, "Bring All to Front", selectors.arrangeInFront_, "");
        set_object(app, selectors.setWindowsMenu_, window_menu);

        set_object(app, selectors.setMainMenu_, main_menu);
        objc_send(main_menu, selectors.release);
        objc_send(app_menu, selectors.release);
        objc_send(services_menu, selectors.release);
        objc_send(window_menu, selectors.release);

        objc_send(app, selectors.finishLaunching);
        set_bool(app, selectors.activateIgnoringOtherApps_, true);

        app_delegate_class := objc_allocateClassPair(classes.NSObject, "Forbear_App_Delegate", 0);
        class_addMethod(
            app_delegate_class,
            selectors.applicationShouldTerminate_,
            xx (self: *void, _cmd: *void, sender: *void) -> u64 #c_call {
                push_context event_context.* {
                    context.forbear.window.running = false;
                }
                return NSTerminateCancel;
            },
            "Q@:@"
        );
        objc_registerClassPair(app_delegate_class);
        set_object(app, selectors.setDelegate_, objc_send(objc_send(app_delegate_class, selectors.alloc), selectors.init));

        window_delegate_class = objc_allocateClassPair(classes.NSObject, "Forbear_Window_Delegate", 0);
        class_addIvar(window_delegate_class, "forbear_window", size_of(*MacOS_GL_Window), 3, "^v");
        class_addMethod(
            window_delegate_class,
            selectors.windowWillClose_,
            xx (self: *void, _cmd: *void, notification: *void) #c_call {
                window := (cast(**MacOS_GL_Window) (cast(*u8) self + window_delegate_forbear_window_offset)).*;
                window.running = false;
            },
            "v@:@"
        );
        update_size :: (self: *void, _cmd: *void, notification: *void) #c_call {
            window := (cast(**MacOS_GL_Window) (cast(*u8) self + window_delegate_forbear_window_offset)).*;
            push_context event_context.* {
                frame := get_rect(window.view, selectors.frame);
                backing := convert_rect(window.view, selectors.convertRectToBacking_, frame);
                window.width = backing.size.width;
                window.height = backing.size.height;
                window.scale = backing.size.width / frame.size.width;
                objc_send(context.forbear.backend.gl_context, selectors.update);
                if context.forbear.backend.render != null {
                    context.forbear.backend.render(context.forbear.backend.render_data);
                }
            }
        }
        class_addMethod(
            window_delegate_class,
            selectors.windowDidResize_,
            xx update_size,
            "v@:@"
        );
        class_addMethod(
            window_delegate_class,
            selectors.windowDidChangeBackingProperties_,
            xx update_size,
            "v@:@"
        );
        class_addMethod(
            window_delegate_class,
            selectors.windowDidResignKey_,
            xx (self: *void, _cmd: *void, notification: *void) #c_call {
                window := (cast(**MacOS_GL_Window) (cast(*u8) self + window_delegate_forbear_window_offset)).*;
                memset(
                    window.keyboard_state.held.data,
                    0,
                    size_of(type_of(window.keyboard_state.held))
                );
            },
            "v@:@"
        );
        objc_registerClassPair(window_delegate_class);
        window_delegate_forbear_window_offset = ivar_getOffset(class_getInstanceVariable(window_delegate_class, "forbear_window"));

        // TO-DO: We should somehow support acceptsFirstMouse, since it's such a nice feature macOS
        // provides to users. We should provide some sort of API around it, though.
        view_class = objc_allocateClassPair(classes.NSView, "Forbear_Content_View", 0);
        class_addIvar(view_class, "forbear_window", size_of(*MacOS_GL_Window), 3, "^v");
        class_addProtocol(view_class, protocols.NSTextInputClient);
        class_addMethod(
            view_class,
            selectors.acceptsFirstResponder,
            xx (self: *void, _cmd: *void) -> bool #c_call {
                return true;
            },
            "B@:"
        );
        class_addMethod(
            view_class,
            selectors.keyDown_,
            xx (self: *void, _cmd: *void, event: *void) #c_call {
                window := (cast(**MacOS_GL_Window) (  cast(*u8) self
                                                    + view_forbear_window_offset)).*;
                push_context event_context.* {
                    using window.keyboard_state;
                    get_u16: (*void, *void) -> u16 #c_call = xx objc_msgSend;
                    get_bool: (*void, *void) -> bool #c_call = xx objc_msgSend;
                    array_with_object: (*void, *void, *void) -> *void #c_call = xx objc_msgSend;

                    code := get_u16(event, selectors.keyCode);
                    if get_bool(event, selectors.isARepeat) && held[code] != 0 {
                        add_key_event(*events, .REPEATED, held[code]);
                    } else {
                        key := key_from_key_code(code);
                        if key != 0 {
                            add_key_event(*events, .PRESSED, key);
                            held[code] = key;
                        }
                    }
                    if !(get_u64(event, selectors.modifierFlags) & NSEventModifierFlagCommand) {
                        set_object(
                            self,
                            selectors.interpretKeyEvents_,
                            array_with_object(classes.NSArray, selectors.arrayWithObject_, event)
                        );
                    }
                }
            },
            "v@:@"
        );
        update_mouse_position :: (self: *void, _cmd: *void, event: *void) #c_call {
            window := (cast(**MacOS_GL_Window) (cast(*u8) self + view_forbear_window_offset)).*;
            push_context event_context.* {
                get_point: (*void, *void) -> NSPoint #c_call = xx objc_msgSend;
                location := get_point(event, selectors.locationInWindow);
                frame := get_rect(self, selectors.frame);
                window.mouse_state.inside = location.x >= 0
                                         && location.y >= 0
                                         && location.x < frame.size.width
                                         && location.y < frame.size.height;
                window.mouse_state.position = Vector2.{ xx location.x, xx (  frame.size.height
                                                                           - location.y) };
            }
        }
        class_addMethod(view_class, selectors.mouseEntered_, xx update_mouse_position, "v@:@");
        class_addMethod(view_class, selectors.mouseMoved_, xx update_mouse_position, "v@:@");
        class_addMethod(view_class, selectors.mouseDragged_, xx update_mouse_position, "v@:@");
        class_addMethod(view_class, selectors.rightMouseDragged_, xx update_mouse_position, "v@:@");
        class_addMethod(view_class, selectors.otherMouseDragged_, xx update_mouse_position, "v@:@");
        mouse_down :: (self: *void, _cmd: *void, event: *void) #c_call {
            update_mouse_position(self, _cmd, event);
            window := (cast(**MacOS_GL_Window) (cast(*u8) self + view_forbear_window_offset)).*;
            push_context event_context.* {
                button := cast(s64) get_u64(event, selectors.buttonNumber);
                if button < MOUSE_BUTTON_COUNT {
                    mouse_press(*window.mouse_state, xx button, window.mouse_state.position);
                } else {
                    log_error(
                        "received a button that's bigger than what we expected to receive. in theory this can go to 31 button, but we only have LEFT, RIGHT, MIDDLE, BACK and FORWARD. button: %",
                        button
                    );
                }
            }
        }
        class_addMethod(view_class, selectors.mouseDown_, xx mouse_down, "v@:@");
        class_addMethod(view_class, selectors.rightMouseDown_, xx mouse_down, "v@:@");
        class_addMethod(view_class, selectors.otherMouseDown_, xx mouse_down, "v@:@");
        mouse_up :: (self: *void, _cmd: *void, event: *void) #c_call {
            update_mouse_position(self, _cmd, event);
            window := (cast(**MacOS_GL_Window) (cast(*u8) self + view_forbear_window_offset)).*;
            push_context event_context.* {
                button := cast(s64) get_u64(event, selectors.buttonNumber);
                if button < MOUSE_BUTTON_COUNT {
                    mouse_release(*window.mouse_state, xx button);
                } else {
                    log_error(
                        "received a button that's bigger than what we expected to receive. in theory this can go to 31 button, but we only have LEFT, RIGHT, MIDDLE, BACK and FORWARD. button: %",
                        button
                    );
                }
            }
        }
        class_addMethod(view_class, selectors.mouseUp_, xx mouse_up, "v@:@");
        class_addMethod(view_class, selectors.rightMouseUp_, xx mouse_up, "v@:@");
        class_addMethod(view_class, selectors.otherMouseUp_, xx mouse_up, "v@:@");
        class_addMethod(
            view_class,
            selectors.keyUp_,
            xx (self: *void, _cmd: *void, event: *void) #c_call {
                window := (cast(**MacOS_GL_Window) (cast(*u8) self + view_forbear_window_offset)).*;
                push_context event_context.* {
                    using window.keyboard_state;
                    get_u16: (*void, *void) -> u16 #c_call = xx objc_msgSend;
                    code := get_u16(event, selectors.keyCode);
                    if held[code] != 0 {
                        add_key_event(*events, .RELEASED, held[code]);
                        held[code] = 0;
                    }
                }
            },
            "v@:@"
        );
        class_addMethod(
            view_class,
            selectors.flagsChanged_,
            xx (self: *void, _cmd: *void, event: *void) #c_call {
                window := (cast(**MacOS_GL_Window) (cast(*u8) self + view_forbear_window_offset)).*;
                push_context event_context.* {
                    using window.keyboard_state;
                    get_u16: (*void, *void) -> u16 #c_call = xx objc_msgSend;
                    code := get_u16(event, selectors.keyCode);
                    key := key_from_key_code(code);
                    if key != 0 {
                        flags := get_u64(event, selectors.modifierFlags);
                        down: bool;
                        if key == {
                            case .CAPS_LOCK; down = (flags & NSEventModifierFlagCapsLock) != 0;
                            case .FUNCTION; down = (flags & NSEventModifierFlagFunction) != 0;
                            case .CONTROL_LEFT; down = (flags & 0x00000001) != 0;
                            case .SHIFT_LEFT; down = (flags & 0x00000002) != 0;
                            case .SHIFT_RIGHT; down = (flags & 0x00000004) != 0;
                            case .SUPER_LEFT; down = (flags & 0x00000008) != 0;
                            case .SUPER_RIGHT; down = (flags & 0x00000010) != 0;
                            case .ALT_LEFT; down = (flags & 0x00000020) != 0;
                            case .ALT_RIGHT; down = (flags & 0x00000040) != 0;
                            case .CONTROL_RIGHT; down = (flags & 0x00002000) != 0;
                        }

                        if down && held[code] == 0 {
                            add_key_event(*events, .PRESSED, key);
                            held[code] = key;
                        } else if !down && held[code] != 0 {
                            add_key_event(*events, .RELEASED, key);
                            held[code] = 0;
                        }
                    }
                    update_held_keys_by_modifiers(context.forbear.backend, *window.keyboard_state);
                }
            },
            "v@:@"
        );
        class_addMethod(
            view_class,
            selectors.scrollWheel_,
            xx (self: *void, _cmd: *void, event: *void) #c_call {
                window := (cast(**MacOS_GL_Window) (cast(*u8) self + view_forbear_window_offset)).*;
                get_float64: (*void, *void) -> float64 #c_call = xx objc_msgSend;
                get_bool: (*void, *void) -> bool #c_call = xx objc_msgSend;
                dx := cast(float) get_float64(event, selectors.scrollingDeltaX);
                dy := cast(float) get_float64(event, selectors.scrollingDeltaY);
                window.mouse_state.precise_scrolling = get_bool(event, selectors.hasPreciseScrollingDeltas);
                if !window.mouse_state.precise_scrolling {
                    dx *= SCROLL_MULTIPLIER;
                    dy *= SCROLL_MULTIPLIER;
                }
                window.mouse_state.scroll_delta.y -= dy;
                window.mouse_state.scroll_delta.x -= dx;
            },
            "v@:@"
        );
        class_addMethod(
            view_class,
            selectors.mouseExited_,
            xx (self: *void, _cmd: *void, event: *void) #c_call {
                window := (cast(**MacOS_GL_Window) (cast(*u8) self + view_forbear_window_offset)).*;
                window.mouse_state.inside = false;
            },
            "v@:@"
        );
        class_addMethod(
            view_class,
            selectors.insertText_replacementRange_,
            xx (self: *void, _cmd: *void, text: *void, replacement_range: NSRange) #c_call {
                window := (cast(**MacOS_GL_Window) (  cast(*u8) self
                                                    + view_forbear_window_offset)).*;
                send: (*void, *void) -> *void #c_call = xx objc_msgSend;
                is_kind_of_class: (*void, *void, *void) -> bool #c_call = xx objc_msgSend;
                get_length: (*void, *void) -> u64 #c_call = xx objc_msgSend;
                get_bytes: (
                    *void,
                    *void,
                    *u8,
                    u64,
                    *u64,
                    u64,
                    u64,
                    NSRange,
                    *NSRange
                ) -> bool #c_call = xx objc_msgSend;

                characters := text;
                if is_kind_of_class(text, selectors.isKindOfClass_, classes.NSAttributedString) {
                    characters = send(text, sel_registerName("string"));
                }
                used: u64;
                get_bytes(
                    characters,
                    selectors.getBytes_maxLength_usedLength_encoding_options_range_remainingRange_,
                    window.text.data + window.text.count,
                    xx (window.text_buffer.count - window.text.count),
                    *used,
                    NSUTF8StringEncoding,
                    0,
                    .{0, get_length(characters, selectors.length)},
                    null
                );
                window.text.count += xx used;
            },
            "v@:@{_NSRange=QQ}"
        );
        class_addMethod(
            view_class,
            selectors.doCommandBySelector_,
            xx (self: *void, _cmd: *void, selector: *void) #c_call {
            },
            "v@::"
        );
        class_addMethod(
            view_class,
            selectors.setMarkedText_selectedRange_replacementRange_,
            xx (self: *void, _cmd: *void, text: *void, selected_range: NSRange, replacement_range: NSRange) #c_call {
            },
            "v@:@{_NSRange=QQ}{_NSRange=QQ}"
        );
        class_addMethod(
            view_class,
            selectors.unmarkText,
            xx (self: *void, _cmd: *void) #c_call {
            },
            "v@:"
        );
        class_addMethod(
            view_class,
            selectors.selectedRange,
            xx (self: *void, _cmd: *void) -> NSRange #c_call {
                return NSRange.{NSNotFound, 0};
            },
            "{_NSRange=QQ}@:"
        );
        class_addMethod(
            view_class,
            selectors.markedRange,
            xx (self: *void, _cmd: *void) -> NSRange #c_call {
                return NSRange.{NSNotFound, 0};
            },
            "{_NSRange=QQ}@:"
        );
        class_addMethod(
            view_class,
            selectors.hasMarkedText,
            xx (self: *void, _cmd: *void) -> bool #c_call {
                return false;
            },
            "B@:"
        );
        class_addMethod(
            view_class,
            selectors.attributedSubstringForProposedRange_actualRange_,
            xx (self: *void, _cmd: *void, range: NSRange, actual_range: *NSRange) -> *void #c_call {
                return null;
            },
            "@@:{_NSRange=QQ}^{_NSRange=QQ}"
        );
        class_addMethod(
            view_class,
            selectors.validAttributesForMarkedText,
            xx (self: *void, _cmd: *void) -> *void #c_call {
                send: (*void, *void) -> *void #c_call = xx objc_msgSend;
                return send(classes.NSArray, selectors.array);
            },
            "@@:"
        );
        class_addMethod(
            view_class,
            selectors.firstRectForCharacterRange_actualRange_,
            xx (self: *void, _cmd: *void, range: NSRange, actual_range: *NSRange) -> NSRect #c_call {
                return NSRect.{};
            },
            "{CGRect={CGPoint=dd}{CGSize=dd}}@:{_NSRange=QQ}^{_NSRange=QQ}"
        );
        class_addMethod(
            view_class,
            selectors.characterIndexForPoint_,
            xx (self: *void, _cmd: *void, point: NSPoint) -> u64 #c_call {
                return 0;
            },
            "Q@:{CGPoint=dd}"
        );
        objc_registerClassPair(view_class);
        view_forbear_window_offset = ivar_getOffset(class_getInstanceVariable(view_class, "forbear_window"));

        attributes := u32.[
            NSOpenGLPFADoubleBuffer,
            NSOpenGLPFAAccelerated,
            NSOpenGLPFAColorSize, 24,
            NSOpenGLPFAAlphaSize, 8,
            NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion4_1Core,
            0,
        ];
        init_with_attributes: (*void, *void, *u32) -> *void #c_call = xx objc_msgSend;
        pixel_format = init_with_attributes(
            objc_send(classes.NSOpenGLPixelFormat, selectors.alloc),
            selectors.initWithAttributes_,
            attributes.data
        );
        init_with_format: (*void, *void, *void, *void) -> *void #c_call = xx objc_msgSend;
        gl_context = init_with_format(
            objc_send(classes.NSOpenGLContext, selectors.alloc),
            selectors.initWithFormat_shareContext_,
            pixel_format,
            null
        );
        objc_send(gl_context, selectors.makeCurrentContext);
        gl_load(*gl);
    }
    update_backend :: (backend: *MacOS_GL_Backend) {
        pool := objc_send(objc_send(classes.NSAutoreleasePool, selectors.alloc), selectors.init);
        defer objc_send(pool, selectors.drain);
        event_context = *context;

        change_count: (*void, *void) -> s64 #c_call = xx objc_msgSend;
        count := change_count(backend.pasteboard, selectors.changeCount);
        if count != backend.clipboard_change_count {
            backend.clipboard_text.count = 0;
            backend.clipboard_change_count = count;
            string_for_type: (*void, *void, *void) -> *void #c_call = xx objc_msgSend;
            nsstring := string_for_type(
                backend.pasteboard,
                selectors.stringForType_,
                NSPasteboardTypeString
            );
            if nsstring != null {
                utf8 := to_string(cast(*u8) objc_send(nsstring, selectors.UTF8String));
                if utf8.count > backend.clipboard_text_buffer.count {
                    backend.clipboard_text_buffer.data = realloc(
                        backend.clipboard_text_buffer.data,
                        utf8.count,
                        backend.clipboard_text_buffer.count,,
                        context.forbear.parent_allocator
                    );
                    backend.clipboard_text_buffer.count = utf8.count;
                }
                memcpy(backend.clipboard_text_buffer.data, utf8.data, utf8.count);

                backend.clipboard_text.data = backend.clipboard_text_buffer.data;
                backend.clipboard_text.count = utf8.count;
            }
        }

        next_event: (*void, *void, u64, *void, *void, bool) -> *void #c_call = xx objc_msgSend;
        send_event: (*void, *void, *void) #c_call = xx objc_msgSend;
        distant_past := objc_send(classes.NSDate, selectors.distantPast);
        while true {
            event := next_event(
                backend.app,
                selectors.nextEventMatchingMask_untilDate_inMode_dequeue_,
                NSEventMaskAny,
                distant_past,
                NSDefaultRunLoopMode,
                true
            );
            if event {
                if get_u64(event, selectors.type) == NSEventTypeKeyUp
                && get_u64(event, selectors.modifierFlags) & NSEventModifierFlagCommand {
                    // This is a workaround because macOS drops key up events when Command is held,
                    // which would break how forbear does things.
                    send_event(objc_send(backend.app, selectors.keyWindow), selectors.sendEvent_, event);
                } else {
                    send_event(backend.app, selectors.sendEvent_, event);
                }
            } else {
                break;
            }
        }
    }

    Backend :: MacOS_GL_Backend;
    Window :: MacOS_GL_Window;

    create_application :: (name: string, identifier: string, executable: string, icon: string) {
        app := tprint("%/%.app", get_working_directory(), name);
        make_directory_if_it_does_not_exist(tprint("%/Contents/MacOS", app), recursive = true);
        make_directory_if_it_does_not_exist(tprint("%/Contents/Resources", app), recursive = true);
        bundled := tprint("%/Contents/MacOS/%", app, name);
        copy_file(executable, bundled);
        chmod(temp_c_string(bundled), 0x1ED);
        run_command(
            "sips",
            "-s",
            "format",
            "icns",
            icon,
            "--out",
            tprint("%/Contents/Resources/icon.icns", app)
        );
        write_entire_file(
            tprint("%/Contents/Info.plist", app),
            tprint(
                #string PLIST
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                <key>CFBundleExecutable</key><string>%1</string>
                <key>CFBundleIdentifier</key><string>%2</string>
                <key>CFBundleName</key><string>%1</string>
                <key>CFBundleIconFile</key><string>icon.icns</string>
                <key>CFBundlePackageType</key><string>APPL</string>
                <key>NSHighResolutionCapable</key><true/>
                </dict>
                </plist>
                PLIST,
                name,
                identifier
            )
        );
        run_command("codesign", "--force", "--deep", "-s", "-", app);
    }
} else #if OS == .LINUX {
    #scope_file
    WAYLAND_DEBUGGING :: false;
    EGL_DEBUGGING :: false;

    GL_FRAMEBUFFER_FLIP_Y_MESA :: 35771;

    CURSOR_SHAPES :: Wp_Cursor_Shape_Device_V1_Shape.[
        .DEFAULT, .TEXT, .POINTER, .WAIT, .PROGRESS, .CROSSHAIR, .HELP,
        .NOT_ALLOWED, .MOVE, .EW_RESIZE, .NS_RESIZE, .NWSE_RESIZE, .NESW_RESIZE,
    ];

    Wayland_Message_header :: struct {
        object_id: u32;
        opcode: u16;
        size: u16;
    } #no_padding;
    MAX_WAYLAND_MESSAGE_SIZE :: 4096;
    #scope_export
    Wayland_Connection :: struct {
        fd: s32;
        polling_fd: pollfd;

        wl_compositor_id: u32;
        wl_data_device_id: u32;
        wl_data_device_manager_id: u32;
        wl_display_id: u32;
        wl_keyboard_id: u32;
        wl_pointer_id: u32;
        wl_registry_id: u32;
        wl_seat_id: u32;
        wp_cursor_shape_device_id: u32;
        wp_cursor_shape_manager_id: u32;
        wp_fractional_scale_manager_id: u32;
        wp_viewporter_id: u32;
        xdg_wm_base_id: u32;
        zwp_dmabuf_id: u32;

        //
        // TO-DO(depessimization): I do not like that xkb allocates the structs and also does reference counting with
        // them which is quite bad.
        //
        // In the long-term, we should write our own implementation, but Wayland is already
        // taking a lot of the code here which is unfortunate because Wayland is actually most likely not going to
        // include most users.
        //

        xkb: *xkb_context;
        keymap: *xkb_keymap;
        key_state: *xkb_state;
        compose_table: *xkb_compose_table;
        compose_state: *xkb_compose_state;

        reading_buffer: [MAX_WAYLAND_MESSAGE_SIZE]u8;
        pending_reads: []u8;
        reading_fds_buffer: [8]s32;
        pending_read_fds: []s32;

        client_object_interfaces: [..]Interface_Id;
        free_client_object_interface_ids: [..]s64;
        server_object_interfaces: [..]Interface_Id;
    };
    sockaddr_un :: struct {
        sun_family: sa_family_t;
        sun_path: [100]u8;
    };
    init_wayland_connection :: (connection: *Wayland_Connection) {
        connection.fd = socket(AF_UNIX, SOCK.STREAM, 0);
        connection.polling_fd = pollfd.{ fd = connection.fd, events = POLLIN };

        runtime_directory := to_string(getenv("XDG_RUNTIME_DIR"));
        wayland_display := to_string(getenv("WAYLAND_DISPLAY"));
        if trim(wayland_display).count == 0 {
            log_error("$WAYLAND_DISPLAY is not defined, using wayland-0");
            wayland_display = "wayland-0";
        }
        path := tprint("%/%", runtime_directory, wayland_display);

        address: sockaddr_un;
        address.sun_family = AF_UNIX;
        memcpy(cast(*void) address.sun_path.data, cast(*void) path.data, path.count);
        address.sun_path[path.count] = 0;

        if connect(connection.fd, cast(*sockaddr) *address, size_of(sockaddr_un)) != 0 {
            // I once got an errno 2 here and the WAYLAND_DISPLAY env undefined when I started a tmux session in x11 and then
            // reattached to it from Wayland. In that case I was able to fix by setting the env in the rnuning tmux session
            //
            // tmux set-environment -t [SESSION_NAME] WAYLAND_DISPLAY "$WAYLAND_DISPLAY"
            // tmux set-environment -t [SESSION_NAME] XDG_RUNTIME_DIR "$XDG_RUNTIME_DIR"
            //
            log_error("connection failed: %\n", errno());
            exit(-1);
        }
        if WAYLAND_DEBUGGING {
            print("connected to %\n", path);
        }

        connection.wl_display_id = new_wayland_client_object(connection, Interface_Id.WL_DISPLAY);
        connection.wl_registry_id = new_wayland_client_object(connection, Interface_Id.WL_REGISTRY);

        connection.xkb = xkb_context_new(xkb_context_flags.XKB_CONTEXT_NO_FLAGS);

        locale := getenv("LC_ALL");
        if !locale || !locale[0] {
            locale = getenv("LC_CTYPE");
        }
        if !locale || !locale[0] {
            locale = getenv("LANG");
        }
        if !locale || !locale[0] {
            locale = "C".data;
        }
        connection.compose_table = xkb_compose_table_new_from_locale(
            connection.xkb,
            locale,
            .XKB_COMPOSE_COMPILE_NO_FLAGS
        );
        if connection.compose_table {
            connection.compose_state = xkb_compose_state_new(
                connection.compose_table,
                .XKB_COMPOSE_STATE_NO_FLAGS
            );
        } else {
            log_error(
                "no compose table for locale %, dead keys and compose sequences will not work",
                to_string(locale)
            );
        }

        send_wayland_message(
            connection,
            1,
            Wl_Display_Request_Get_Registry.{ registry = connection.wl_registry_id }
        );
        sync_id := new_wayland_client_object(connection, .WL_CALLBACK);
        send_wayland_message(
            connection,
            connection.wl_display_id,
            Wl_Display_Request_Sync.{ callback = sync_id }
        );
        synced := false;
        while !synced {
            event := next_event(connection);
            if !event.something {
                poll(connection);
                continue;
            }

            update_wayland_connection(connection, event);
            if event.message.type == {
                case Wl_Registry_Event_Global;
                    bind_global :: (
                        connection: *Wayland_Connection,
                        interface_id: Interface_Id,
                        global: Wl_Registry_Event_Global,
                        version := U32_MAX
                    ) -> u32 {
                        id := new_wayland_client_object(connection, interface_id);
                        send_wayland_message(
                            connection,
                            connection.wl_registry_id,
                            Wl_Registry_Request_Bind.{
                                name = global.name,
                                interface_name = global.interface_name,
                                version = ifx version == U32_MAX then
                                    min(INTERFACES[interface_id].version, global.version)
                                else
                                    min(version, global.version),
                                id = id,
                            }
                        );
                        return id;
                    }

                    global := cast(*Wl_Registry_Event_Global) event.data;
                    if global.interface_name == "wl_compositor" {
                        connection.wl_compositor_id = bind_global(
                            connection,
                            Interface_Id.WL_COMPOSITOR,
                            global
                        );
                    } else if global.interface_name == "xdg_wm_base" {
                        connection.xdg_wm_base_id = bind_global(
                            connection,
                            Interface_Id.XDG_WM_BASE,
                            global
                        );
                    } else if global.interface_name == "zwp_linux_dmabuf_v1" {
                        // version 3 of this makes it easier for us to get the buffer types back
                        connection.zwp_dmabuf_id = bind_global(
                            connection,
                            Interface_Id.ZWP_LINUX_DMABUF_V1,
                            global,
                            3
                        );
                    } else if global.interface_name == "wl_seat" {
                        connection.wl_seat_id = bind_global(
                            connection,
                            Interface_Id.WL_SEAT,
                            global
                        );
                    } else if global.interface_name == "wp_viewporter" {
                        connection.wp_viewporter_id = bind_global(
                            connection,
                            Interface_Id.WP_VIEWPORTER,
                            global
                        );
                    } else if global.interface_name == "wp_fractional_scale_manager_v1" {
                        connection.wp_fractional_scale_manager_id = bind_global(
                            connection,
                            Interface_Id.WP_FRACTIONAL_SCALE_MANAGER_V1,
                            global
                        );
                    } else if global.interface_name == "wp_cursor_shape_manager_v1" {
                        connection.wp_cursor_shape_manager_id = bind_global(
                            connection,
                            Interface_Id.WP_CURSOR_SHAPE_MANAGER_V1,
                            global
                        );
                    } else if global.interface_name == "wl_data_device_manager" {
                        connection.wl_data_device_manager_id = bind_global(
                            connection,
                            Interface_Id.WL_DATA_DEVICE_MANAGER,
                            global
                        );
                    }
                case Wl_Callback_Event_Done;
                    synced = true;
            }

            reset_temporary_storage();
        }
        assert(connection.wl_compositor_id != 0, "expected wl_compositor to have been bound");
        assert(connection.xdg_wm_base_id != 0, "expected xdg_wm_base to have been bound");
        assert(connection.zwp_dmabuf_id != 0, "expected zwp_dmabuf to have been bound");
        if connection.wl_data_device_manager_id != 0 && connection.wl_seat_id != 0 {
            connection.wl_data_device_id = new_wayland_client_object(connection, .WL_DATA_DEVICE);
            send_wayland_message(
                connection,
                connection.wl_data_device_manager_id,
                Wl_Data_Device_Manager_Request_Get_Data_Device.{
                    id = connection.wl_data_device_id,
                    seat = connection.wl_seat_id
                }
            );
        }
    }
    update_wayland_connection :: (connection: *Wayland_Connection, event: Wayland_Event) {
        if event.object_id == connection.wl_display_id {
            if event.message.type == {
                case Wl_Display_Event_Delete_Id;
                    delete := cast(*Wl_Display_Event_Delete_Id) event.data;
                    array_add(*connection.free_client_object_interface_ids, delete.id);
                case Wl_Display_Event_Error;
                    error := cast(*Wl_Display_Event_Error) event.data;
                    log_error(
                        "protocol error on object % (%): code %, %",
                        error.object_id,
                        connection.client_object_interfaces[error.object_id - 1],
                        error.code,
                        error.message
                    );
                    exit(-1);
            }
        } else if event.object_id == connection.xdg_wm_base_id
               && event.message.type == Xdg_Wm_Base_Event_Ping {
            ping := cast(*Xdg_Wm_Base_Event_Ping) event.data;
            send_wayland_message(
                connection,
                connection.xdg_wm_base_id,
                Xdg_Wm_Base_Request_Pong.{ping.serial}
            );
        } else if event.object_id == connection.wl_seat_id
               && event.message.type == Wl_Seat_Event_Capabilities {
            capabilities := cast(*Wl_Seat_Event_Capabilities) event.data;
            if (capabilities.capabilities & .POINTER) && connection.wl_pointer_id == 0 {
                connection.wl_pointer_id = new_wayland_client_object(connection, .WL_POINTER);
                send_wayland_message(
                    connection,
                    connection.wl_seat_id,
                    Wl_Seat_Request_Get_Pointer.{ id = connection.wl_pointer_id }
                );

                connection.wp_cursor_shape_device_id = new_wayland_client_object(
                    connection,
                    .WP_CURSOR_SHAPE_DEVICE_V1
                );
                send_wayland_message(
                    connection,
                    connection.wp_cursor_shape_manager_id,
                    Wp_Cursor_Shape_Manager_V1_Request_Get_Pointer.{
                        cursor_shape_device = connection.wp_cursor_shape_device_id,
                        pointer = connection.wl_pointer_id
                    }
                );
            }
            if (capabilities.capabilities & .KEYBOARD) && connection.wl_keyboard_id == 0 {
                connection.wl_keyboard_id = new_wayland_client_object(connection, .WL_KEYBOARD);
                send_wayland_message(
                    connection,
                    connection.wl_seat_id,
                    Wl_Seat_Request_Get_Keyboard.{ id = connection.wl_keyboard_id }
                );
            }
        } else if event.object_id == connection.wl_keyboard_id {
            if event.message.type == {
                case Wl_Keyboard_Event_Keymap;
                    keymap := cast(*Wl_Keyboard_Event_Keymap) event.data;
                    defer close(cast(s32) keymap.fd);
                    assert(keymap.format == .XKB_V1, "unsupported keymap format");
                    memory := mmap(
                        null,
                        keymap.size,
                        PROT_READ,
                        MAP_PRIVATE,
                        cast(s32) keymap.fd,
                        0
                    );
                    defer munmap(memory, keymap.size);
                    assert(memory != MAP_FAILED, "could not map the keymap");
                    if connection.key_state {
                        xkb_state_unref(connection.key_state);
                    }
                    if connection.keymap {
                        xkb_keymap_unref(connection.keymap);
                    }
                    connection.keymap = xkb_keymap_new_from_string(
                        connection.xkb,
                        memory,
                        .XKB_KEYMAP_FORMAT_TEXT_V1,
                        .XKB_KEYMAP_COMPILE_NO_FLAGS
                    );
                    connection.key_state = xkb_state_new(connection.keymap);
                case Wl_Keyboard_Event_Modifiers;
                    modifiers := cast(*Wl_Keyboard_Event_Modifiers) event.data;
                    xkb_state_update_mask(
                        connection.key_state,
                        modifiers.mods_depressed,
                        modifiers.mods_latched,
                        modifiers.mods_locked,
                        0, 0, modifiers.group
                    );
            }
        }
    }
    poll :: (connection: *Wayland_Connection, timeout_ms: s32 = 1000) {
        polling_result := poll(*connection.polling_fd, 1, timeout_ms);
        if polling_result == {
            case 0;
                log_error("Timed out while waiting for the socket to have something readable");
                exit(-1);
            case -1;
                log_error("Failed to poll the compositor's socket: %", errno());
                exit(-1);
        }
    }

    track_wayland_server_object :: (
        connection: *Wayland_Connection,
        interface_id: Interface_Id,
        id: u32
    ) {
        index := id - WAYLAND_SERVER_OBJECT_ID_CUTOFF;
        if connection.server_object_interfaces.count < index + 1 {
            array_resize(*connection.server_object_interfaces, index + 1);
        }
        connection.server_object_interfaces[index] = interface_id;
    }
    new_wayland_client_object :: (
        connection: *Wayland_Connection,
        interface_id: Interface_Id
    ) -> u32 {
        if connection.free_client_object_interface_ids.count > 0 {
            // we reuse ids that have been deleted/freed
            id := pop(*connection.free_client_object_interface_ids);
            connection.client_object_interfaces[id - 1] = interface_id;

            return xx id;
        } else {
            array_add(*connection.client_object_interfaces, interface_id);
            return xx connection.client_object_interfaces.count;
        }
    }

    Wayland_Event :: struct {
        something: bool;
        message: Message_Info;
        data: *void;
        object_id: u32;
    };
    WAYLAND_SERVER_OBJECT_ID_CUTOFF :: 0xff000000;
    next_event :: (connection: *Wayland_Connection, wait := false) -> Wayland_Event {
        while  connection.pending_reads.count < size_of(Wayland_Message_header)
            || connection.pending_reads.count < (cast(*Wayland_Message_header) connection.pending_reads.data).size {
            leftover := connection.pending_reads.count;
            copy(connection.reading_buffer.data, connection.pending_reads.data, leftover);

            flags: MSG = .CMSG_CLOEXEC;
            if !wait {
                flags |= .DONTWAIT;
            }
            control: struct {
                using header: cmsghdr;
                fds: [8]s32;
            };
            iov := iovec.{
                iov_base = connection.reading_buffer.data + leftover,
                iov_len = xx (connection.reading_buffer.count - leftover)
            };
            message_header := msghdr.{
                msg_iov = *iov,
                msg_iovlen = 1,
                msg_control = *control,
                msg_controllen = size_of(type_of(control))
            };
            result := recvmsg(connection.fd, *message_header, flags);
            assert(
                !(message_header.msg_flags & xx MSG.CTRUNC),
                "control buffer too small, file descriptors were dropped"
            );
            if result == 0 {
                log_error("compositor closed the connection");
                exit(-1);
            }
            if result == -1 {
                error_code := errno();
                if error_code == EINTR {
                    continue;
                }
                if error_code == EAGAIN {
                    return Wayland_Event.{};
                }
                log_error("failed to read back from socket: %\n", error_code);
                exit(-1);
            }
            if message_header.msg_controllen > 0 {
                assert(   control.header.cmsg_level == SOL_SOCKET
                       && control.header.cmsg_type == xx SCM.RIGHTS);

                new_fds_count := (  cast(s64) control.header.cmsg_len
                                  - size_of(cmsghdr)) / size_of(s32);
                assert(connection.pending_read_fds.count + new_fds_count <= connection.reading_fds_buffer.count, "too many file descriptors pending");
                memcpy(
                    *connection.reading_fds_buffer[connection.pending_read_fds.count],
                    control.fds.data,
                    new_fds_count * size_of(s32)
                );
                connection.pending_read_fds.data = connection.reading_fds_buffer.data;
                connection.pending_read_fds.count += new_fds_count;
            }

            connection.pending_reads = array_view(connection.reading_buffer, 0, result + leftover);
        }

        incoming_message_header := cast(*Wayland_Message_header) connection.pending_reads.data;

        object_interface_id: Interface_Id;
        if incoming_message_header.object_id >= WAYLAND_SERVER_OBJECT_ID_CUTOFF {
            // means it's a server object id
            object_interface_id = connection.server_object_interfaces[incoming_message_header.object_id - WAYLAND_SERVER_OBJECT_ID_CUTOFF];
        } else {
            object_interface_id = connection.client_object_interfaces[incoming_message_header.object_id - 1];
        }
        message_info: Message_Info = MESSAGES[
            INTERFACES[object_interface_id].first_event + incoming_message_header.opcode
        ];

        incoming_message := array_view(connection.pending_reads, size_of(Wayland_Message_header), incoming_message_header.size - size_of(Wayland_Message_header));
        connection.pending_reads.data += incoming_message_header.size;
        connection.pending_reads.count -= incoming_message_header.size;

        data := parse_wayland_message(incoming_message, message_info, *connection.pending_read_fds);

        if WAYLAND_DEBUGGING {
            print("\n");
            print("message received\n");
            print("event.type %\n", message_info.type);
            print("object interface %\n", object_interface_id);
            print("\n");
        }

        return Wayland_Event.{
            message = message_info,
            data = data,
            something = true,
            object_id = incoming_message_header.object_id,
        };
    }
    // TO-DO(depessimization): we should be buffering the messages and flushing them instead of sending them all one by one
    writing_buffer: [MAX_WAYLAND_MESSAGE_SIZE]u8;
    send_wayland_message :: (connection: *Wayland_Connection, object_id: u32, message: $T) {
        bytes := array_view(writing_buffer, 0, size_of(Wayland_Message_header));

        m := message;
        message_type_info := type_info(T);

        add_bytes :: (bytes: *[]u8, source: *void, count: s64) {
            old := bytes.count;
            bytes.count = old + count;
            assert(bytes.count < MAX_WAYLAND_MESSAGE_SIZE);
            memcpy(bytes.data + old, source, count);
        }

        pad_to_four :: (bytes: *[]u8) {
            while bytes.count % 4 {
                bytes.count += 1;
                assert(bytes.count < MAX_WAYLAND_MESSAGE_SIZE);
            }
        }

        fd_to_send: s32 = -1;

        for T.ARGS {
            arg_member := message_type_info.members[it_index + 2];
            source := (cast(*u8) *m) + arg_member.offset_in_bytes;
            if it == {
                case .FILE_DESCRIPTOR;
                    fd_to_send = (cast(*s32) source).*;
                case .STRING;
                    value := (cast(*string) source).*;
                    length: u32 = xx (value.count + 1);
                    add_bytes(*bytes, *length, 4);
                    add_bytes(*bytes, value.data, value.count);
                    bytes.count += 1;
                    assert(bytes.count < MAX_WAYLAND_MESSAGE_SIZE);
                    bytes[bytes.count - 1] = 0;
                    pad_to_four(*bytes);
                case .ARRAY;
                    value := (cast(*[]u8) source).*;
                    count: u32 = xx value.count;
                    add_bytes(*bytes, *count, 4);
                    add_bytes(*bytes, value.data, value.count);
                    pad_to_four(*bytes);
                case;
                    add_bytes(*bytes, source, 4);
            }
        }

        header := cast(*Wayland_Message_header) bytes.data;
        header.object_id = object_id;
        header.opcode = T.OPCODE;
        header.size = xx bytes.count;

        if WAYLAND_DEBUGGING {
            print("\n");
            print("message sent\n");
            print("event %\n", T);
            print("\n");
        }

        iov := iovec.{ bytes.data, xx bytes.count };
        msg_header: msghdr;
        msg_header.msg_iov = *iov;
        msg_header.msg_iovlen = 1;

        control: [24] u8;
        if fd_to_send != -1 {
            cmsg := cast(*cmsghdr) control.data;
            cmsg.cmsg_len = 20;
            cmsg.cmsg_level = SOL_SOCKET;
            cmsg.cmsg_type = xx SCM.RIGHTS;
            (cast(*s32) (control.data + 16)).* = fd_to_send;
            msg_header.msg_control = control.data;
            msg_header.msg_controllen = control.count;
        }

        result := sendmsg(connection.fd, *msg_header, .NOSIGNAL);

        if result == -1 {
            error_code := errno();
            if error_code == EPIPE {
                log_error("compositor closed the connection, draining what it sent before closing:");
                while true {
                    next_event(connection);
                }
            }
            log_error("could not send wayland message: %\n", error_code);
            exit(-1);
        }
        memset(writing_buffer.data, 0, bytes.count);

        assert(result == bytes.count, "incomplete message was sent. something went wrong");
    }
    parsing_buffer : [MAX_MESSAGE_STRUCT_SIZE]u8;
    parse_wayland_message :: (bytes: []u8, message_info: Message_Info, fds: *[]s32) -> *void {
        args := array_view(ARGS, message_info.first_arg, message_info.arg_count);
        message_type_info := cast(*Type_Info_Struct) message_info.type;

        untyped_message_bytes := array_view(parsing_buffer, 0, message_type_info.runtime_size);

        remainder := bytes;
        for args {
            // + 1 because we want to igonre OPCODE and ARGS
            arg_member := message_type_info.members[it_index + 2];

            arg_type_info := cast(*Type_Info) arg_member.type;
            if it == {
                case ProtocolType.FILE_DESCRIPTOR;
                    assert(fds.count > 0, "a messaged named a file descriptor that never arrived");
                    fd := fds.*[0];
                    memcpy(*untyped_message_bytes[arg_member.offset_in_bytes], *fd, size_of(s32));
                    for 0..fds.count - 2 {
                        // move all fds one index down
                        fds.*[it] = fds.*[it + 1];
                    }
                    fds.count -= 1;
                case ProtocolType.STRING;
                    value: string;
                    // we subtract one because this is a C string, with a NULL terminator
                    value.count = xx (cast(*u32) remainder.data).* - 1;
                    remainder.data += 4;

                    value.data = remainder.data;
                    remainder.data += (value.count + 4) & ~3; // account for the padding to four, and the -1 we did before
                    memcpy(
                        cast(*void) *untyped_message_bytes[arg_member.offset_in_bytes],
                        cast(*void) *value,
                        arg_type_info.runtime_size
                    );
                case ProtocolType.ARRAY;
                    value: []u8;
                    value.count = xx (cast(*u32) remainder.data).*;
                    remainder.data += 4;

                    value.data = remainder.data;
                    remainder.data += (value.count + 3) & ~3;
                    memcpy(
                        cast(*void) *untyped_message_bytes[arg_member.offset_in_bytes],
                        cast(*void) *value,
                        arg_type_info.runtime_size
                    );
                case ProtocolType.INT; #through;
                case ProtocolType.FIXED; #through;
                case ProtocolType.OBJECT; #through;
                case ProtocolType.NEW_ID; #through;
                case ProtocolType.UINT;
                    memcpy(
                        cast(*void) *untyped_message_bytes[arg_member.offset_in_bytes],
                        cast(*void) remainder.data,
                        arg_type_info.runtime_size
                    );
                    remainder.data += arg_type_info.runtime_size;
            }
        }

        return cast(*void) untyped_message_bytes.data;
    }

    Wayland_EGL_Window :: struct {
        wl_surface_id: u32;
        wl_buffer_params_id: u32;
        wl_frame_callback_id: u32;
        wp_viewport_id: u32;
        wp_fractional_scale_id: u32;

        xdg_surface_id: u32;
        // only top level windows are supported. there are also popups
        xdg_toplevel_id: u32;

        width: s32;
        logical_width: s32;
        height: s32;
        logical_height: s32;
        scale: float64 = 1.0;
        theme: Preferred_Theme;

        text_buffer: [MAX_WAYLAND_MESSAGE_SIZE]u8;
        text: string;
        keyboard_state: Keyboard_State;
        mouse_state: Mouse_State;
        scroll_delta: Vector2;

        buffers: [2]Wayland_EGL_Buffer;
        current: s64;

        waiting_for_vblank: bool;
        running := true;
    };
    Wayland_EGL_Buffer :: struct {
        wl_buffer_id: u32;
        gbm_buffer_object: *gbm_bo;
        egl_image: EGLImage;
        texture: GLuint;
        fbo: GLuint;
        busy: bool;
    };
    init_window :: (
        backend: *Backend,
        window: *Wayland_EGL_Window,
        width: float64,
        height: float64,
        title: string,
        min_width := FLOAT64_NAN,
        min_height := FLOAT64_NAN,
        max_width := FLOAT64_NAN,
        max_height := FLOAT64_NAN
    ) {
        window.logical_width = xx width;
        window.logical_height = xx height;
        window.theme = .LIGHT;

        init_keyboard_state(*window.keyboard_state);

        window.text.data = window.text_buffer.data;

        connection := *backend.connection;
        window.wl_surface_id = new_wayland_client_object(connection, Interface_Id.WL_SURFACE);
        send_wayland_message(
            connection,
            connection.wl_compositor_id,
            Wl_Compositor_Request_Create_Surface.{ id = window.wl_surface_id }
        );
        if connection.wp_viewporter_id != 0 && connection.wp_fractional_scale_manager_id != 0 {
            window.wp_viewport_id = new_wayland_client_object(connection, .WP_VIEWPORT);
            send_wayland_message(
                connection,
                connection.wp_viewporter_id,
                Wp_Viewporter_Request_Get_Viewport.{ id = window.wp_viewport_id, surface = window.wl_surface_id }
            );
            window.wp_fractional_scale_id = new_wayland_client_object(
                connection,
                .WP_FRACTIONAL_SCALE_V1
            );
            send_wayland_message(
                connection,
                connection.wp_fractional_scale_manager_id,
                Wp_Fractional_Scale_Manager_V1_Request_Get_Fractional_Scale.{ id = window.wp_fractional_scale_id, surface = window.wl_surface_id }
            );
        }
        window.xdg_surface_id = new_wayland_client_object(connection, Interface_Id.XDG_SURFACE);
        send_wayland_message(
            connection,
            connection.xdg_wm_base_id,
            Xdg_Wm_Base_Request_Get_Xdg_Surface.{ id = window.xdg_surface_id, surface = window.wl_surface_id }
        );
        window.xdg_toplevel_id = new_wayland_client_object(connection, Interface_Id.XDG_TOPLEVEL);
        send_wayland_message(
            connection,
            window.xdg_surface_id,
            Xdg_Surface_Request_Get_Toplevel.{ id = window.xdg_toplevel_id }
        );
        send_wayland_message(
            connection,
            window.xdg_toplevel_id,
            Xdg_Toplevel_Request_Set_Title.{ title = title }
        );
        if !isnan(min_width) || !isnan(min_height) {
            send_wayland_message(
                connection,
                window.xdg_toplevel_id,
                Xdg_Toplevel_Request_Set_Min_Size.{
                    width = ifx isnan(min_width) then 0 else cast(s32) min_width,
                    height = ifx isnan(min_height) then 0 else cast(s32) min_height,
                }
            );
        }
        if !isnan(max_width) || !isnan(max_height) {
            send_wayland_message(
                connection,
                window.xdg_toplevel_id,
                Xdg_Toplevel_Request_Set_Max_Size.{
                    width = ifx isnan(max_width) then 0 else cast(s32) max_width,
                    height = ifx isnan(max_height) then 0 else cast(s32) max_height,
                }
            );
        }
        send_wayland_message(connection, window.wl_surface_id, Wl_Surface_Request_Commit.{});

        for *buffer: window.buffers {
            glGenTextures(1, *buffer.texture);
            glGenFramebuffers(1, *buffer.fbo);
            glBindFramebuffer(GL_FRAMEBUFFER, buffer.fbo);
            glFramebufferParameteri(GL_FRAMEBUFFER, GL_FRAMEBUFFER_FLIP_Y_MESA, xx GL_TRUE);
        }
    }
    can_draw :: (window: Wayland_EGL_Window) -> bool #c_call {
        return !window.waiting_for_vblank
            && window.buffers[window.current].wl_buffer_id != 0
            && !window.buffers[window.current].busy;
    }
    update_window :: (backend: *Backend, window: *Wayland_EGL_Window, event: Wayland_Event) {
        probably_create_buffers :: (backend: *Backend, window: *Wayland_EGL_Window) {
            scale_120 := cast(s64)(window.scale * 120 + 0.5);
            window.width = xx ((window.logical_width * scale_120 + 60) / 120);
            window.height = xx ((window.logical_height * scale_120 + 60) / 120);
            for *buffer: window.buffers {
                should_create_buffer := buffer.gbm_buffer_object == null
                                     || gbm_bo_get_width(buffer.gbm_buffer_object) != xx window.width
                                     || gbm_bo_get_height(buffer.gbm_buffer_object) != xx window.height;

                if should_create_buffer {
                    if buffer.egl_image != null {
                        if eglDestroyImage(
                            context.forbear.backend.egl_display,
                            buffer.egl_image
                        ) != 1 {
                            log_error("failed to destroy previous egl image: %\n", eglGetError());
                            exit(-1);
                        }
                    }
                    if buffer.gbm_buffer_object != null {
                        gbm_bo_destroy(buffer.gbm_buffer_object);
                    }

                    buffer.gbm_buffer_object = gbm_bo_create_with_modifiers2(
                        backend.device, xx window.width, xx window.height,
                        GBM_FORMAT_ABGR8888, backend.dmabuf_modifiers.data,
                        xx backend.dmabuf_modifiers.count, xx gbm_bo_flags.USE_RENDERING
                    );
                    if buffer.gbm_buffer_object == null {
                        log_error("failed to create gbm buffer object\n");
                        exit(-1);
                    }

                    fd, offset, stride, modifier_lo, modifier_hi: s64;
                    modifier := gbm_bo_get_modifier(buffer.gbm_buffer_object);
                    plane_count := gbm_bo_get_plane_count(buffer.gbm_buffer_object);
                    assert(plane_count == 1, "expecting the buffer to have only one plane");
                    modifier_lo = xx (modifier & 0xFFFFFFFF);
                    modifier_hi = xx (modifier >> 32);
                    fd = xx gbm_bo_get_fd_for_plane(buffer.gbm_buffer_object, 0);
                    defer close(xx fd);
                    offset = xx gbm_bo_get_offset(buffer.gbm_buffer_object, 0);
                    stride = xx gbm_bo_get_stride_for_plane(buffer.gbm_buffer_object, 0);

                    attributes := EGLAttrib.[
                        EGL_WIDTH, xx window.width,
                        EGL_HEIGHT, xx window.height,
                        EGL_LINUX_DRM_FOURCC_EXT, GBM_FORMAT_ABGR8888,
                        EGL_DMA_BUF_PLANE0_FD_EXT, fd,
                        EGL_DMA_BUF_PLANE0_OFFSET_EXT, offset,
                        EGL_DMA_BUF_PLANE0_PITCH_EXT, stride,
                        EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT, modifier_lo,
                        EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT, modifier_hi,
                        EGL_NONE,
                    ];
                    buffer.egl_image = eglCreateImage(
                        backend.egl_display,
                        null,
                        EGL_LINUX_DMA_BUF_EXT,
                        null,
                        attributes.data
                    );
                    if buffer.egl_image == null {
                        log_error("failed to create frame buffer: %\n", eglGetError());
                        exit(-1);
                    }

                    glBindTexture(GL_TEXTURE_2D, buffer.texture);
                    glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, buffer.egl_image);
                    glBindFramebuffer(GL_FRAMEBUFFER, buffer.fbo);
                    glFramebufferTexture2D(
                        GL_FRAMEBUFFER,
                        GL_COLOR_ATTACHMENT0,
                        GL_TEXTURE_2D,
                        buffer.texture,
                        0
                    );
                    assert(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
                    window.wl_buffer_params_id = new_wayland_client_object(
                        *backend.connection,
                        Interface_Id.ZWP_LINUX_BUFFER_PARAMS_V1
                    );

                    send_wayland_message(
                        *backend.connection,
                        backend.connection.zwp_dmabuf_id,
                        Zwp_Linux_Dmabuf_V1_Request_Create_Params.{
                            params_id = window.wl_buffer_params_id,
                        }
                    );
                    send_wayland_message(
                        *backend.connection,
                        window.wl_buffer_params_id,
                        Zwp_Linux_Buffer_Params_V1_Request_Add.{
                            fd = xx fd,
                            plane_idx = 0,
                            offset = xx offset,
                            stride = xx stride,
                            modifier_lo = xx modifier_lo,
                            modifier_hi = xx modifier_hi,
                        }
                    );

                    previous_buffer_id := buffer.wl_buffer_id;
                    buffer.wl_buffer_id = new_wayland_client_object(
                        *backend.connection,
                        Interface_Id.WL_BUFFER
                    );
                    buffer.busy = false;
                    send_wayland_message(
                        *backend.connection,
                        window.wl_buffer_params_id,
                        Zwp_Linux_Buffer_Params_V1_Request_Create_Immed.{
                            buffer_id = buffer.wl_buffer_id,
                            width = window.width,
                            height = window.height,
                            format = GBM_FORMAT_ABGR8888,
                            flags = 0,
                        }
                    );

                    send_wayland_message(
                        *backend.connection,
                        window.wl_buffer_params_id,
                        Zwp_Linux_Buffer_Params_V1_Request_Destroy.{ }
                    );
                    window.wl_buffer_params_id = 0;


                    if window.wp_viewport_id != 0 {
                        send_wayland_message(
                            *backend.connection,
                            window.wp_viewport_id,
                            Wp_Viewport_Request_Set_Destination.{ width = window.logical_width, height = window.logical_height }
                        );
                    } else {
                        send_wayland_message(
                            *backend.connection,
                            window.wl_surface_id,
                            Wl_Surface_Request_Set_Buffer_Scale.{ scale = xx window.scale }
                        );
                    }

                    if previous_buffer_id != 0 {
                        send_wayland_message(
                            *backend.connection,
                            previous_buffer_id,
                            Wl_Buffer_Request_Destroy.{}
                        );
                    }
                }
            }
        }

        if     event.object_id == window.xdg_surface_id
            && event.message.type == Xdg_Surface_Event_Configure {
            configure := cast(*Xdg_Surface_Event_Configure) event.data;
            send_wayland_message(
                *backend.connection,
                window.xdg_surface_id,
                Xdg_Surface_Request_Ack_Configure.{ serial = configure.serial }
            );
            probably_create_buffers(backend, window);
        } else if event.object_id == window.xdg_toplevel_id {
            if event.message.type == {
                case Xdg_Toplevel_Event_Close;
                    window.waiting_for_vblank = false;
                    window.running = false;
                case Xdg_Toplevel_Event_Configure;
                    configure := cast(*Xdg_Toplevel_Event_Configure) event.data;
                    if configure.width {
                        window.logical_width = configure.width;
                    }
                    if configure.height {
                        window.logical_height = configure.height;
                    }
            }
        } else if event.object_id == window.wp_fractional_scale_id
               && event.message.type == Wp_Fractional_Scale_V1_Event_Preferred_Scale {
            preferred_scale := cast(*Wp_Fractional_Scale_V1_Event_Preferred_Scale) event.data;
            window.scale = (cast(float64)preferred_scale.scale) / 120.0;
            if window.buffers[0].gbm_buffer_object != null {
                // this should only ever recreate a buffer, never create one
                probably_create_buffers(backend, window);
            }
        } else if event.object_id == window.wl_surface_id
               && event.message.type == Wl_Surface_Event_Preferred_Buffer_Scale
               && window.wp_fractional_scale_id == 0 {
            preferred_scale := cast(*Wl_Surface_Event_Preferred_Buffer_Scale) event.data;
            window.scale = xx preferred_scale.factor;
            if window.buffers[0].gbm_buffer_object != null {
                // this should only ever recreate a buffer, never create one
                probably_create_buffers(backend, window);
            }
        } else if event.object_id == window.wl_frame_callback_id
               && event.message.type == Wl_Callback_Event_Done {
            window.waiting_for_vblank = false;
            window.wl_frame_callback_id = 0;
            if EXIT_ON_FIRST_FRAME {
                window.running = false;
            }
        } else if event.object_id == window.wl_buffer_params_id
               && event.message.type == Zwp_Linux_Buffer_Params_V1_Event_Failed {
            log_error("compositor failed to import the dmabuf (%x%)", window.width, window.height);
            exit(-1);
        } else if event.object_id == backend.connection.wl_pointer_id {
            using window.mouse_state;
            if event.message.type == {
                // TO-DO: support pointer gestures https://wayland.app/protocols/pointer-gestures-unstable-v1
                case Wl_Pointer_Event_Enter;
                    enter := cast(*Wl_Pointer_Event_Enter) event.data;
                    if window.wl_surface_id == enter.surface {
                        serial = enter.serial;
                        inside = true;

                        position = Vector2.{
                            cast(float) enter.surface_x,
                            cast(float) enter.surface_y,
                        } / 256.0;
                        send_wayland_message(
                            *backend.connection,
                            backend.connection.wp_cursor_shape_device_id,
                            Wp_Cursor_Shape_Device_V1_Request_Set_Shape.{
                                serial = window.mouse_state.serial,
                                shape = CURSOR_SHAPES[window.mouse_state.cursor],
                            }
                        );
                    }
                case Wl_Pointer_Event_Leave;
                    leave := cast(*Wl_Pointer_Event_Leave) event.data;
                    if window.wl_surface_id == leave.surface {
                        inside = false;
                    }
                case Wl_Pointer_Event_Warp;
                    warp := cast(*Wl_Pointer_Event_Warp) event.data;
                    position = Vector2.{
                        cast(float) warp.surface_x,
                        cast(float) warp.surface_y,
                    } / 256.0;
                case Wl_Pointer_Event_Motion;
                    motion := cast(*Wl_Pointer_Event_Motion) event.data;
                    position = Vector2.{
                        cast(float) motion.surface_x,
                        cast(float) motion.surface_y,
                    } / 256.0;
                case Wl_Pointer_Event_Button;
                    button := cast(*Wl_Pointer_Event_Button) event.data;
                    // 0x110 through 0x117 are the buttons defined in the enum, in the same order as these are enumerated
                    index: s64 = xx (button.button - 0x110);
                    if index >= 0 && index < pressed.count {
                        if button.state == .RELEASED {
                            mouse_release(*window.mouse_state, xx index);
                        } else if button.state == .PRESSED {
                            mouse_press(*window.mouse_state, xx index, window.mouse_state.position);
                        }
                    }
                    backend.clipboard_selection_serial = button.serial;
                case Wl_Pointer_Event_Axis_Source;
                    source := (cast(*Wl_Pointer_Event_Axis_Source) event.data).axis_source;
                    precise_scrolling = source == .FINGER || source == .CONTINUOUS;
                case Wl_Pointer_Event_Axis;
                    axis := cast(*Wl_Pointer_Event_Axis) event.data;
                    if axis.axis == .HORIZONTAL_SCROLL {
                        scroll_delta.x += cast(float) axis.value / 256.0;
                    } else if axis.axis == .VERTICAL_SCROLL {
                        scroll_delta.y += cast(float) axis.value / 256.0;
                    }
                    // TO-DO: handle all of the remaining pointer events:
                    // - wl_pointer::axis_relative_direction
                    // - wl_pointer::axis_value120
                    // - wl_pointer::axis_discrete
                    // - wl_pointer::axis_stop
                    // - wl_pointer::axis_frame
            }
        } else if event.object_id == backend.connection.wl_keyboard_id {
            using window.keyboard_state;
            if event.message.type == {
                case Wl_Keyboard_Event_Enter;
                    enter := cast(*Wl_Keyboard_Event_Enter) event.data;
                    if enter.surface == window.wl_surface_id {
                        inside = true;
                        serial = enter.serial;

                        keys: []u32;
                        keys.data = cast(*u32) enter.keys.data;
                        keys.count = enter.keys.count / size_of(u32);
                        for code: keys {
                            xkb_key_code := code + 8;
                            symbol := xkb_state_key_get_one_sym(
                                backend.connection.key_state,
                                xkb_key_code
                            );
                            if symbol > 0 {
                                key := key_from_keysym(symbol);
                                held[xkb_key_code] = key;
                            }
                        }
                    }
                case Wl_Keyboard_Event_Leave;
                    leave := cast(*Wl_Keyboard_Event_Leave) event.data;
                    if leave.surface == window.wl_surface_id {
                        inside = false;
                        repeating_key_code = 0;
                        xkb_compose_state_reset(backend.connection.compose_state);
                        memset(held.data, 0, size_of(type_of(held)));
                    }
                case Wl_Keyboard_Event_Repeat_Info;
                    repeat_info := cast(*Wl_Keyboard_Event_Repeat_Info) event.data;
                    repeat_rate = repeat_info.rate;
                    repeat_delay = repeat_info.delay;
                case Wl_Keyboard_Event_Modifiers;
                    update_held_keys_by_modifiers(backend, *window.keyboard_state);
                case Wl_Keyboard_Event_Key;
                    // TO-DO(bug): I have my keyboard options set as `caps:ctrl_modifier` meant to map caps lock to
                    // control. It works on most programs, but not on forbear for some reason.
                    key_event := cast(*Wl_Keyboard_Event_Key) event.data;
                    backend.clipboard_selection_serial = key_event.serial;
                    xkb_key_code := key_event.key + 8;
                    if key_event.state == .RELEASED {
                        key := held[xkb_key_code];
                        if key != 0 {
                            add_key_event(*events, .RELEASED, key);
                            held[xkb_key_code] = 0;
                            if xkb_key_code == repeating_key_code {
                                repeating_key_code = 0;
                            }
                        }
                    } else if key_event.state == .PRESSED {
                        symbol := xkb_state_key_get_one_sym(
                            backend.connection.key_state,
                            xkb_key_code
                        );
                        if symbol > 0 {
                            key := key_from_keysym(symbol);
                            if key != 0 {
                                add_key_event(*events, .PRESSED, key);
                                held[xkb_key_code] = key;
                            }

                            utf8: [64]u8;
                            compose_handled := false;
                            compose := backend.connection.compose_state;
                            if compose {
                                if xkb_compose_state_feed(
                                    compose,
                                    symbol
                                ) == .XKB_COMPOSE_FEED_ACCEPTED {
                                    status := xkb_compose_state_get_status(compose);
                                    if status == .XKB_COMPOSE_COMPOSING {
                                        compose_handled = true;
                                    } else if status == .XKB_COMPOSE_COMPOSED {
                                        length := xkb_compose_state_get_utf8(
                                            compose,
                                            utf8.data,
                                            utf8.count
                                        );
                                        append_text(
                                            to_string(utf8.data, length),
                                            *window.text,
                                            window.text_buffer
                                        );
                                        xkb_compose_state_reset(compose);
                                        compose_handled = true;
                                    } else if status == .XKB_COMPOSE_CANCELLED {
                                        xkb_compose_state_reset(compose);
                                        compose_handled = true;
                                    }
                                }
                            }
                            if !compose_handled {
                                append_text(
                                    key_text(backend.connection.key_state, xkb_key_code, utf8),
                                    *window.text,
                                    window.text_buffer
                                );
                            }
                            if     key != 0
                                && repeat_rate > 0
                                && xkb_keymap_key_repeats(backend.connection.keymap, xkb_key_code) {
                                repeating_key = key;
                                repeating_key_code = xkb_key_code;
                                next_repeat = seconds_since_init()
                                            + (cast(float)repeat_delay) / 1000.0;
                            }
                        }
                    } else if key_event.state == .REPEATED {
                        key := held[xkb_key_code];
                        if key != 0 {
                            add_key_event(*events, .REPEATED, key);
                            utf8: [64]u8;
                            append_text(
                                key_text(backend.connection.key_state, xkb_key_code, utf8),
                                *window.text,
                                window.text_buffer
                            );
                        }
                    }
            }
        }

        for *buffer: window.buffers {
            if     event.object_id == buffer.wl_buffer_id
                && event.message.type == Wl_Buffer_Event_Release {
                buffer.busy = false;
            }
        }
    }

    Atlas_Entry :: struct {
        uv_min: Vector2;
        uv_max: Vector2;
    };

    Wayland_EGL_Backend :: struct {
        egl_display: EGLDisplay;
        egl_context: EGLContext;

        dri_fd: s32;
        device: *gbm_device;

        clipboard_selection_serial: u32;
        clipboard_text_buffer: string;
        clipboard_mime_is_text: bool;
        clipboard_wl_data_source_id: u32;
        clipboard_text: string;

        dmabuf_modifiers: [..]u64;

        connection: Wayland_Connection;
    };
    glEGLImageTargetTexture2DOES: (target: GLenum, image: *void) #c_call;
    GBM_FORMAT_ABGR8888 :: 0x34324241;
    DRM_FORMAT_MOD_INVALID :: 0x00ffffffffffffff;
    init_backend :: (backend: *Wayland_EGL_Backend) {
        signal(SIGPIPE, SIG_IGN);
        init_wayland_connection(*backend.connection);

        // TO-DO: this is hardcoded device, it can be wrong, and it can possibly not be the one the compositor is
        // using. we should use the version 4 of zwp_dmabuf which introduces a feedback event that tells us which
        // device the compositor is using
        backend.dri_fd = open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
        if backend.dri_fd == -1 {
            log_error("could not open /dev/dri/renderD128: %\n", errno());
            exit(-1);
        }
        backend.device = gbm_create_device(backend.dri_fd);
        if backend.device == null {
            log_error("could not create the gbm device\n");
            exit(-1);
        }
        backend.egl_display = eglGetPlatformDisplay(EGL_PLATFORM_GBM_KHR, backend.device, null);
        major: s32;
        minor: s32;
        if eglInitialize(backend.egl_display, *major, *minor) != 1 {
            log_error("could not initialize egl");
            exit(-1);
        }
        if eglBindAPI(EGL_OPENGL_API) != 1 {
            log_error("could not bind opengl through egl");
            exit(-1);
        }
        egl_context_attributes := EGLint.[
            EGL_CONTEXT_MAJOR_VERSION, 3,
            EGL_CONTEXT_MINOR_VERSION, 3,
            EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,
            EGL_NONE
        ];
        backend.egl_context = eglCreateContext(
            backend.egl_display,
            null,
            null,
            egl_context_attributes.data
        );
        eglMakeCurrent(backend.egl_display, null, null, backend.egl_context);
        gl_load(*gl, xx eglGetProcAddress);

        if EGL_DEBUGGING {
            print("loaded OpenGL %.%\n", gl_version_major, gl_version_minor);
            print("opengl renderer %\n", to_string(glGetString(GL_RENDERER)));
        }

        glEGLImageTargetTexture2DOES = xx eglGetProcAddress("glEGLImageTargetTexture2DOES");
        if glEGLImageTargetTexture2DOES == null {
            log_error("glEGLImageTargetTexture2DOES is not supported\n");
            exit(-1);
        }

        sync_id := new_wayland_client_object(*backend.connection, .WL_CALLBACK);
        send_wayland_message(
            *backend.connection,
            backend.connection.wl_display_id,
            Wl_Display_Request_Sync.{ callback = sync_id }
        );
        synced := false;
        while !synced {
            event := next_event(*backend.connection);
            if !event.something {
                poll(*backend.connection);
                continue;
            }

            update_wayland_connection(*backend.connection, event);
            if event.message.type == {
                case Zwp_Linux_Dmabuf_V1_Event_Modifier;
                    m := cast(*Zwp_Linux_Dmabuf_V1_Event_Modifier) event.data;
                    modifier := ((cast(u64) m.modifier_hi) << 32) | m.modifier_lo;
                    if     m.format == GBM_FORMAT_ABGR8888
                        && gbm_device_get_format_modifier_plane_count(backend.device, GBM_FORMAT_ABGR8888, modifier) == 1 {
                        array_add(*backend.dmabuf_modifiers, modifier);
                    }
                case Wl_Callback_Event_Done;
                    synced = true;
            }

            reset_temporary_storage();
        }
        if backend.dmabuf_modifiers.count == 0 {
            log_error("the compositor doesn't accept ABGR8888 dmabufs or all modifiers require more than one plane, so forbear can't render to it.\n");
            // TO-DO(long-term): should we be falling back to other formats and support them in these kinds of cases?
            exit(-1);
        }
    }
    update_backend :: (backend: *Wayland_EGL_Backend, event: Wayland_Event) {
        update_wayland_connection(*backend.connection, event);

        if event.message.type == Wl_Data_Offer_Event_Offer {
            offer := cast(*Wl_Data_Offer_Event_Offer) event.data;
            if offer.mime_type == "text/plain;charset=utf-8" {
                backend.clipboard_mime_is_text = true;
            }
        } else if event.object_id == backend.connection.wl_data_device_id
               && event.message.type == Wl_Data_Device_Event_Data_Offer {
            offer := cast(*Wl_Data_Device_Event_Data_Offer) event.data;
            track_wayland_server_object(*backend.connection, .WL_DATA_OFFER, offer.id);
            backend.clipboard_mime_is_text = false;
        } else if event.object_id == backend.connection.wl_data_device_id
               && event.message.type == Wl_Data_Device_Event_Selection {
            selection := cast(*Wl_Data_Device_Event_Selection) event.data;
            using backend;
            if selection.id != 0 {
                if clipboard_wl_data_source_id == 0 {
                    clipboard_text.count = 0;
                    if clipboard_mime_is_text {
                        fds: [2]s32;
                        if pipe(*fds) == 0 {
                            send_wayland_message(
                                *connection,
                                selection.id,
                                Wl_Data_Offer_Request_Receive.{
                                    mime_type = "text/plain;charset=utf-8",
                                    fd = cast(Fd) fds[1]
                                }
                            );
                            close(fds[1]);

                            while true {
                                if clipboard_text.count == clipboard_text_buffer.count {
                                    new_count := max(clipboard_text_buffer.count * 2, 4096);
                                    clipboard_text_buffer.data = realloc(
                                        clipboard_text_buffer.data,
                                        new_count,
                                        clipboard_text_buffer.count,,
                                        context.forbear.parent_allocator
                                    );
                                    clipboard_text_buffer.count = new_count;
                                }
                                result := read(
                                    fds[0],
                                    clipboard_text_buffer.data + clipboard_text.count,
                                    xx (clipboard_text_buffer.count - clipboard_text.count)
                                );
                                if result <= 0 break;
                                clipboard_text.count += result;
                            }
                            clipboard_text.data = clipboard_text_buffer.data;
                            close(fds[0]);
                        }
                    }
                }
                send_wayland_message(*connection, selection.id, Wl_Data_Offer_Request_Destroy.{});
            } else {
                clipboard_text.count = 0;
                clipboard_mime_is_text = false;
            }
        } else if event.object_id == backend.connection.wl_data_device_id
               && event.message.type == Wl_Data_Device_Event_Enter {
            enter := cast(*Wl_Data_Device_Event_Enter) event.data;
            if enter.id != 0 {
                send_wayland_message(
                    *backend.connection,
                    enter.id,
                    Wl_Data_Offer_Request_Destroy.{}
                );
            }
        } else if event.message.type == Wl_Data_Source_Event_Send {
            send := cast(*Wl_Data_Source_Event_Send) event.data;
            fd := cast(s32) send.fd;
            if event.object_id == backend.clipboard_wl_data_source_id {
                written := 0;
                while written < backend.clipboard_text.count {
                    result := write(
                        fd,
                        backend.clipboard_text.data + written,
                        xx (backend.clipboard_text.count - written)
                    );
                    if result > 0 {
                        written += result;
                    } else {
                        break;
                    }
                }
            }
            close(fd);
        } else if event.object_id == backend.clipboard_wl_data_source_id
               && event.message.type == Wl_Data_Source_Event_Cancelled {
            send_wayland_message(
                *backend.connection,
                backend.clipboard_wl_data_source_id,
                Wl_Data_Source_Request_Destroy.{}
            );
            backend.clipboard_wl_data_source_id = 0;
        }
    }

    Backend :: Wayland_EGL_Backend;
    Window :: Wayland_EGL_Window;
}

Direction :: enum u8 { HORIZONTAL; VERTICAL; };
DIRECTIONS :: Direction.[.HORIZONTAL, .VERTICAL];
opposite :: (direction: Direction) -> Direction {
    if #complete direction == {
        case .HORIZONTAL;
            return .VERTICAL;
        case .VERTICAL;
            return .HORIZONTAL;
    }
}

Sizing :: struct {
    Kind :: enum u8 {
        FIT; FIXED; GROW;
    };

    kind: Kind;

    union {
        fixed: float;
        // A ratio with respect to the opposite axis.
        ratio: float;
        // Grows to fill available space, taking a proportional share based on the factor. A factor of 2.0 claims twice the space
        // of 1.0.
        grow: float;
    }
};
fit :: () -> Sizing {
    return Sizing.{ kind = .FIT };
}
fixed :: (value: float) -> Sizing {
    return Sizing.{ kind = .FIXED, fixed = value };
}
grow :: (value := 1.0) -> Sizing {
    return Sizing.{ kind = .GROW, grow = value };
}

Line_Height :: struct {
    Kind :: enum u8 {
        PERCENTAGE; FIXED;
    };

    kind: Kind;

    union {
        percentage: float;
        fixed: float;
    }
};
line_height_percentage :: (value: float) -> Line_Height {
    return Line_Height.{ kind = .PERCENTAGE, percentage = value };
}
line_height_fixed :: (value: float) -> Line_Height {
    return Line_Height.{ kind = .FIXED, fixed = value };
}

Shadow :: struct {
    offset: Sides;
    blur_radius: float;
    spread: float;
    color: Vector4;
};

Alignment :: enum u8 { START; CENTER; END; };

// Will modify the minimum size of layout boxes that wrap text accordingly
// character => largest character
// word => largest word
// none => all in one line
Text_Wrapping :: enum u8 {
    // Uses a simple greedy algorithm to break on word boundaries
    WORD;
    CHARACTER;
    NONE;
};

// TO-DO: implement WRAP as an option
Overflow :: enum u8 { VISIBLE; HIDDEN; };

Sides :: struct {
    x: Vector2;
    y: Vector2;
};
#scope_file
get :: (sides: Sides, direction: Direction) -> Vector2 {
    if direction == .HORIZONTAL {
        return sides.x;
    } else {
        return sides.y;
    }
}
#scope_export
all :: (value: float) -> Sides {
    return Sides.{
        x = make_vector2(value),
        y = make_vector2(value),
    };
}
in_line :: (value: float) -> Sides {
    return Sides.{
        x = make_vector2(value),
        y = make_vector2(0.0),
    };
}
in_line :: (sides: Sides, value: float) -> Sides {
    return Sides.{
        x = make_vector2(value),
        y = sides.y
    };
}
block :: (value: float) -> Sides {
    return Sides.{
        x = make_vector2(0.0),
        y = make_vector2(value),
    };
}
block :: (sides: Sides, value: float) -> Sides {
    return Sides.{
        x = sides.x,
        y = make_vector2(value),
    };
}
left :: (value: float) -> Sides {
    return Sides.{
        x = Vector2.{ x = value, y = 0.0 },
        y = make_vector2(0.0),
    };
}
left :: (sides: Sides, value: float) -> Sides {
    return Sides.{
        x = Vector2.{ x = value, y = sides.x.y },
        y = sides.y,
    };
}
right :: (value: float) -> Sides {
    return Sides.{
        x = Vector2.{ x = 0.0, y = value },
        y = make_vector2(0.0),
    };
}
right :: (sides: Sides, value: float) -> Sides {
    return Sides.{
        x = Vector2.{ x = sides.x.x, y = value },
        y = sides.y,
    };
}
top :: (value: float) -> Sides {
    return Sides.{
        x = make_vector2(0.0),
        y = Vector2.{ x = value, y = 0.0 },
    };
}
top :: (sides: Sides, value: float) -> Sides {
    return Sides.{
        x = sides.x,
        y = Vector2.{ x = value, y = sides.y.y },
    };
}
bottom :: (value: float) -> Sides {
    return Sides.{
        x = make_vector2(0.0),
        y = Vector2.{ x = 0.0, y = value },
    };
}
bottom :: (sides: Sides, value: float) -> Sides {
    return Sides.{
        x = sides.x,
        y = Vector2.{ x = sides.y.x, y = value },
    };
}
Padding :: Sides;
Margin :: Sides;
Border_Width :: Sides;

CURSOR_COUNT :: #run enum_highest_value(Cursor) + 1;
Cursor :: enum u8 {
    DEFAULT;
    TEXT;
    POINTER;
    WAIT;
    PROGRESS;
    CROSSHAIR;
    HELP;
    NOT_ALLOWED;
    MOVE;
    EW_RESIZE;
    NS_RESIZE;
    NWSE_RESIZE;
    NESW_RESIZE;
};

Border_Style :: enum u32 { SOLID; DASHED; };

Text_Direction :: enum u32 {
    DONT_KNOW :: kbts_direction_enum.KBTS_DIRECTION_DONT_KNOW;
    LEFT_TO_RIGHT :: kbts_direction_enum.KBTS_DIRECTION_LTR;
    RIGHT_TO_LEFT :: kbts_direction_enum.KBTS_DIRECTION_RTL;
}
Language :: enum u32 {
    DONT_KNOW :: kbts_language_enum.KBTS_LANGUAGE_DONT_KNOW;
    A_HMAO :: kbts_language_enum.KBTS_LANGUAGE_A_HMAO;
    AARI :: kbts_language_enum.KBTS_LANGUAGE_AARI;
    ABAZA :: kbts_language_enum.KBTS_LANGUAGE_ABAZA;
    ABKHAZIAN :: kbts_language_enum.KBTS_LANGUAGE_ABKHAZIAN;
    ACHI :: kbts_language_enum.KBTS_LANGUAGE_ACHI;
    ACHOLI :: kbts_language_enum.KBTS_LANGUAGE_ACHOLI;
    ADYGHE :: kbts_language_enum.KBTS_LANGUAGE_ADYGHE;
    AFAR :: kbts_language_enum.KBTS_LANGUAGE_AFAR;
    AFRIKAANS :: kbts_language_enum.KBTS_LANGUAGE_AFRIKAANS;
    AGAW :: kbts_language_enum.KBTS_LANGUAGE_AGAW;
    AITON :: kbts_language_enum.KBTS_LANGUAGE_AITON;
    AKAN :: kbts_language_enum.KBTS_LANGUAGE_AKAN;
    ALBANIAN :: kbts_language_enum.KBTS_LANGUAGE_ALBANIAN;
    ALSATIAN :: kbts_language_enum.KBTS_LANGUAGE_ALSATIAN;
    ALTAI :: kbts_language_enum.KBTS_LANGUAGE_ALTAI;
    ALUO :: kbts_language_enum.KBTS_LANGUAGE_ALUO;
    AMERICAN_PHONETIC :: kbts_language_enum.KBTS_LANGUAGE_AMERICAN_PHONETIC;
    AMHARIC :: kbts_language_enum.KBTS_LANGUAGE_AMHARIC;
    ANGLO_SAXON :: kbts_language_enum.KBTS_LANGUAGE_ANGLO_SAXON;
    ARABIC :: kbts_language_enum.KBTS_LANGUAGE_ARABIC;
    ARAGONESE :: kbts_language_enum.KBTS_LANGUAGE_ARAGONESE;
    ARAKANESE :: kbts_language_enum.KBTS_LANGUAGE_ARAKANESE;
    ARAKWAL :: kbts_language_enum.KBTS_LANGUAGE_ARAKWAL;
    ARMENIAN :: kbts_language_enum.KBTS_LANGUAGE_ARMENIAN;
    ARMENIAN_EAST :: kbts_language_enum.KBTS_LANGUAGE_ARMENIAN_EAST;
    AROMANIAN :: kbts_language_enum.KBTS_LANGUAGE_AROMANIAN;
    ARPITAN :: kbts_language_enum.KBTS_LANGUAGE_ARPITAN;
    ASSAMESE :: kbts_language_enum.KBTS_LANGUAGE_ASSAMESE;
    ASTURIAN :: kbts_language_enum.KBTS_LANGUAGE_ASTURIAN;
    ATHAPASKAN :: kbts_language_enum.KBTS_LANGUAGE_ATHAPASKAN;
    ATSINA :: kbts_language_enum.KBTS_LANGUAGE_ATSINA;
    AVAR :: kbts_language_enum.KBTS_LANGUAGE_AVAR;
    AVATIME :: kbts_language_enum.KBTS_LANGUAGE_AVATIME;
    AWADHI :: kbts_language_enum.KBTS_LANGUAGE_AWADHI;
    AYMARA :: kbts_language_enum.KBTS_LANGUAGE_AYMARA;
    AZERBAIJANI :: kbts_language_enum.KBTS_LANGUAGE_AZERBAIJANI;
    BADAGA :: kbts_language_enum.KBTS_LANGUAGE_BADAGA;
    BAGHELKHANDI :: kbts_language_enum.KBTS_LANGUAGE_BAGHELKHANDI;
    BAGRI :: kbts_language_enum.KBTS_LANGUAGE_BAGRI;
    BALANTE :: kbts_language_enum.KBTS_LANGUAGE_BALANTE;
    BALINESE :: kbts_language_enum.KBTS_LANGUAGE_BALINESE;
    BALKAR :: kbts_language_enum.KBTS_LANGUAGE_BALKAR;
    BALTI :: kbts_language_enum.KBTS_LANGUAGE_BALTI;
    BALUCHI :: kbts_language_enum.KBTS_LANGUAGE_BALUCHI;
    BAMBARA :: kbts_language_enum.KBTS_LANGUAGE_BAMBARA;
    BAMILEKE :: kbts_language_enum.KBTS_LANGUAGE_BAMILEKE;
    BANDA :: kbts_language_enum.KBTS_LANGUAGE_BANDA;
    BANDJALANG :: kbts_language_enum.KBTS_LANGUAGE_BANDJALANG;
    BANGLA :: kbts_language_enum.KBTS_LANGUAGE_BANGLA;
    BASHKIR :: kbts_language_enum.KBTS_LANGUAGE_BASHKIR;
    BASQUE :: kbts_language_enum.KBTS_LANGUAGE_BASQUE;
    BATAK :: kbts_language_enum.KBTS_LANGUAGE_BATAK;
    BATAK_ALAS_KLUET :: kbts_language_enum.KBTS_LANGUAGE_BATAK_ALAS_KLUET;
    BATAK_ANGKOLA :: kbts_language_enum.KBTS_LANGUAGE_BATAK_ANGKOLA;
    BATAK_DAIRI :: kbts_language_enum.KBTS_LANGUAGE_BATAK_DAIRI;
    BATAK_KARO :: kbts_language_enum.KBTS_LANGUAGE_BATAK_KARO;
    BATAK_MANDAILING :: kbts_language_enum.KBTS_LANGUAGE_BATAK_MANDAILING;
    BATAK_SIMALUNGUN :: kbts_language_enum.KBTS_LANGUAGE_BATAK_SIMALUNGUN;
    BATAK_TOBA :: kbts_language_enum.KBTS_LANGUAGE_BATAK_TOBA;
    BAULE :: kbts_language_enum.KBTS_LANGUAGE_BAULE;
    BAVARIAN :: kbts_language_enum.KBTS_LANGUAGE_BAVARIAN;
    BELARUSIAN :: kbts_language_enum.KBTS_LANGUAGE_BELARUSIAN;
    BEMBA :: kbts_language_enum.KBTS_LANGUAGE_BEMBA;
    BENCH :: kbts_language_enum.KBTS_LANGUAGE_BENCH;
    BERBER :: kbts_language_enum.KBTS_LANGUAGE_BERBER;
    BETI :: kbts_language_enum.KBTS_LANGUAGE_BETI;
    BETTE_KURUMA :: kbts_language_enum.KBTS_LANGUAGE_BETTE_KURUMA;
    BHILI :: kbts_language_enum.KBTS_LANGUAGE_BHILI;
    BHOJPURI :: kbts_language_enum.KBTS_LANGUAGE_BHOJPURI;
    BHUTANESE :: kbts_language_enum.KBTS_LANGUAGE_BHUTANESE;
    BIBLE_CREE :: kbts_language_enum.KBTS_LANGUAGE_BIBLE_CREE;
    BIKOL :: kbts_language_enum.KBTS_LANGUAGE_BIKOL;
    BILEN :: kbts_language_enum.KBTS_LANGUAGE_BILEN;
    BISHNUPRIYA_MANIPURI :: kbts_language_enum.KBTS_LANGUAGE_BISHNUPRIYA_MANIPURI;
    BISLAMA :: kbts_language_enum.KBTS_LANGUAGE_BISLAMA;
    BLACKFOOT :: kbts_language_enum.KBTS_LANGUAGE_BLACKFOOT;
    BODO :: kbts_language_enum.KBTS_LANGUAGE_BODO;
    BOSNIAN :: kbts_language_enum.KBTS_LANGUAGE_BOSNIAN;
    BOUYEI :: kbts_language_enum.KBTS_LANGUAGE_BOUYEI;
    BRAHUI :: kbts_language_enum.KBTS_LANGUAGE_BRAHUI;
    BRAJ_BHASHA :: kbts_language_enum.KBTS_LANGUAGE_BRAJ_BHASHA;
    BRETON :: kbts_language_enum.KBTS_LANGUAGE_BRETON;
    BUGIS :: kbts_language_enum.KBTS_LANGUAGE_BUGIS;
    BULGARIAN :: kbts_language_enum.KBTS_LANGUAGE_BULGARIAN;
    BUMTHANGKHA :: kbts_language_enum.KBTS_LANGUAGE_BUMTHANGKHA;
    BURMESE :: kbts_language_enum.KBTS_LANGUAGE_BURMESE;
    BURUSHASKI :: kbts_language_enum.KBTS_LANGUAGE_BURUSHASKI;
    CAJUN_FRENCH :: kbts_language_enum.KBTS_LANGUAGE_CAJUN_FRENCH;
    CARRIER :: kbts_language_enum.KBTS_LANGUAGE_CARRIER;
    CATALAN :: kbts_language_enum.KBTS_LANGUAGE_CATALAN;
    CAYUGA :: kbts_language_enum.KBTS_LANGUAGE_CAYUGA;
    CEBUANO :: kbts_language_enum.KBTS_LANGUAGE_CEBUANO;
    CENTRAL_YUPIK :: kbts_language_enum.KBTS_LANGUAGE_CENTRAL_YUPIK;
    CHAHA_GURAGE :: kbts_language_enum.KBTS_LANGUAGE_CHAHA_GURAGE;
    CHAMORRO :: kbts_language_enum.KBTS_LANGUAGE_CHAMORRO;
    CHATTISGARHI :: kbts_language_enum.KBTS_LANGUAGE_CHATTISGARHI;
    CHECHEN :: kbts_language_enum.KBTS_LANGUAGE_CHECHEN;
    CHEROKEE :: kbts_language_enum.KBTS_LANGUAGE_CHEROKEE;
    CHEYENNE :: kbts_language_enum.KBTS_LANGUAGE_CHEYENNE;
    CHICHEWA :: kbts_language_enum.KBTS_LANGUAGE_CHICHEWA;
    CHIGA :: kbts_language_enum.KBTS_LANGUAGE_CHIGA;
    CHIMILA :: kbts_language_enum.KBTS_LANGUAGE_CHIMILA;
    CHIN :: kbts_language_enum.KBTS_LANGUAGE_CHIN;
    CHINANTEC :: kbts_language_enum.KBTS_LANGUAGE_CHINANTEC;
    CHINESE_PHONETIC :: kbts_language_enum.KBTS_LANGUAGE_CHINESE_PHONETIC;
    CHINESE_SIMPLIFIED :: kbts_language_enum.KBTS_LANGUAGE_CHINESE_SIMPLIFIED;
    CHINESE_TRADITIONAL :: kbts_language_enum.KBTS_LANGUAGE_CHINESE_TRADITIONAL;
    CHINESE_TRADITIONAL_HONG_KONG :: kbts_language_enum.KBTS_LANGUAGE_CHINESE_TRADITIONAL_HONG_KONG;
    CHINESE_TRADITIONAL_MACAO :: kbts_language_enum.KBTS_LANGUAGE_CHINESE_TRADITIONAL_MACAO;
    CHIPEWYAN :: kbts_language_enum.KBTS_LANGUAGE_CHIPEWYAN;
    CHITTAGONIAN :: kbts_language_enum.KBTS_LANGUAGE_CHITTAGONIAN;
    CHOCTAW :: kbts_language_enum.KBTS_LANGUAGE_CHOCTAW;
    CHUKCHI :: kbts_language_enum.KBTS_LANGUAGE_CHUKCHI;
    CHURCH_SLAVONIC :: kbts_language_enum.KBTS_LANGUAGE_CHURCH_SLAVONIC;
    CHUUKESE :: kbts_language_enum.KBTS_LANGUAGE_CHUUKESE;
    CHUVASH :: kbts_language_enum.KBTS_LANGUAGE_CHUVASH;
    COMORIAN :: kbts_language_enum.KBTS_LANGUAGE_COMORIAN;
    COMOX :: kbts_language_enum.KBTS_LANGUAGE_COMOX;
    COPTIC :: kbts_language_enum.KBTS_LANGUAGE_COPTIC;
    CORNISH :: kbts_language_enum.KBTS_LANGUAGE_CORNISH;
    CORSICAN :: kbts_language_enum.KBTS_LANGUAGE_CORSICAN;
    CREE :: kbts_language_enum.KBTS_LANGUAGE_CREE;
    CREOLES :: kbts_language_enum.KBTS_LANGUAGE_CREOLES;
    CRIMEAN_TATAR :: kbts_language_enum.KBTS_LANGUAGE_CRIMEAN_TATAR;
    CRIOULO :: kbts_language_enum.KBTS_LANGUAGE_CRIOULO;
    CROATIAN :: kbts_language_enum.KBTS_LANGUAGE_CROATIAN;
    CYPRIOT_ARABIC :: kbts_language_enum.KBTS_LANGUAGE_CYPRIOT_ARABIC;
    CZECH :: kbts_language_enum.KBTS_LANGUAGE_CZECH;
    DAGBANI :: kbts_language_enum.KBTS_LANGUAGE_DAGBANI;
    DAN :: kbts_language_enum.KBTS_LANGUAGE_DAN;
    DANGME :: kbts_language_enum.KBTS_LANGUAGE_DANGME;
    DANISH :: kbts_language_enum.KBTS_LANGUAGE_DANISH;
    DARGWA :: kbts_language_enum.KBTS_LANGUAGE_DARGWA;
    DARI :: kbts_language_enum.KBTS_LANGUAGE_DARI;
    DAYI :: kbts_language_enum.KBTS_LANGUAGE_DAYI;
    DEFAULT :: kbts_language_enum.KBTS_LANGUAGE_DEFAULT;
    DEHONG_DAI :: kbts_language_enum.KBTS_LANGUAGE_DEHONG_DAI;
    DHANGU :: kbts_language_enum.KBTS_LANGUAGE_DHANGU;
    DHIVEHI :: kbts_language_enum.KBTS_LANGUAGE_DHIVEHI;
    DHUWAL :: kbts_language_enum.KBTS_LANGUAGE_DHUWAL;
    DIMLI :: kbts_language_enum.KBTS_LANGUAGE_DIMLI;
    DINKA :: kbts_language_enum.KBTS_LANGUAGE_DINKA;
    DIVEHI :: kbts_language_enum.KBTS_LANGUAGE_DIVEHI;
    DJAMBARRPUYNGU :: kbts_language_enum.KBTS_LANGUAGE_DJAMBARRPUYNGU;
    DOGRI :: kbts_language_enum.KBTS_LANGUAGE_DOGRI;
    DOGRI_MACROLANGUAGE :: kbts_language_enum.KBTS_LANGUAGE_DOGRI_MACROLANGUAGE;
    DUNGAN :: kbts_language_enum.KBTS_LANGUAGE_DUNGAN;
    DUTCH :: kbts_language_enum.KBTS_LANGUAGE_DUTCH;
    DZONGKHA :: kbts_language_enum.KBTS_LANGUAGE_DZONGKHA;
    EASTERN_ABENAKI :: kbts_language_enum.KBTS_LANGUAGE_EASTERN_ABENAKI;
    EASTERN_CHAM :: kbts_language_enum.KBTS_LANGUAGE_EASTERN_CHAM;
    EASTERN_CREE :: kbts_language_enum.KBTS_LANGUAGE_EASTERN_CREE;
    EASTERN_MANINKAKAN :: kbts_language_enum.KBTS_LANGUAGE_EASTERN_MANINKAKAN;
    EASTERN_PWO_KAREN :: kbts_language_enum.KBTS_LANGUAGE_EASTERN_PWO_KAREN;
    EBIRA :: kbts_language_enum.KBTS_LANGUAGE_EBIRA;
    EDO :: kbts_language_enum.KBTS_LANGUAGE_EDO;
    EFIK :: kbts_language_enum.KBTS_LANGUAGE_EFIK;
    EMBERA_BAUDO :: kbts_language_enum.KBTS_LANGUAGE_EMBERA_BAUDO;
    EMBERA_CATIO :: kbts_language_enum.KBTS_LANGUAGE_EMBERA_CATIO;
    EMBERA_CHAMI :: kbts_language_enum.KBTS_LANGUAGE_EMBERA_CHAMI;
    EMBERA_TADO :: kbts_language_enum.KBTS_LANGUAGE_EMBERA_TADO;
    ENGLISH :: kbts_language_enum.KBTS_LANGUAGE_ENGLISH;
    EPENA :: kbts_language_enum.KBTS_LANGUAGE_EPENA;
    ERZYA :: kbts_language_enum.KBTS_LANGUAGE_ERZYA;
    ESPERANTO :: kbts_language_enum.KBTS_LANGUAGE_ESPERANTO;
    ESTONIAN :: kbts_language_enum.KBTS_LANGUAGE_ESTONIAN;
    EVEN :: kbts_language_enum.KBTS_LANGUAGE_EVEN;
    EVENKI :: kbts_language_enum.KBTS_LANGUAGE_EVENKI;
    EWE :: kbts_language_enum.KBTS_LANGUAGE_EWE;
    FALAM_CHIN :: kbts_language_enum.KBTS_LANGUAGE_FALAM_CHIN;
    FANG :: kbts_language_enum.KBTS_LANGUAGE_FANG;
    FANTI :: kbts_language_enum.KBTS_LANGUAGE_FANTI;
    FAROESE :: kbts_language_enum.KBTS_LANGUAGE_FAROESE;
    FEFE :: kbts_language_enum.KBTS_LANGUAGE_FEFE;
    FIJIAN :: kbts_language_enum.KBTS_LANGUAGE_FIJIAN;
    FILIPINO :: kbts_language_enum.KBTS_LANGUAGE_FILIPINO;
    FINNISH :: kbts_language_enum.KBTS_LANGUAGE_FINNISH;
    FLEMISH :: kbts_language_enum.KBTS_LANGUAGE_FLEMISH;
    FON :: kbts_language_enum.KBTS_LANGUAGE_FON;
    FOREST_ENETS :: kbts_language_enum.KBTS_LANGUAGE_FOREST_ENETS;
    FRENCH :: kbts_language_enum.KBTS_LANGUAGE_FRENCH;
    FRENCH_ANTILLEAN :: kbts_language_enum.KBTS_LANGUAGE_FRENCH_ANTILLEAN;
    FRISIAN :: kbts_language_enum.KBTS_LANGUAGE_FRISIAN;
    FRIULIAN :: kbts_language_enum.KBTS_LANGUAGE_FRIULIAN;
    FULAH :: kbts_language_enum.KBTS_LANGUAGE_FULAH;
    FUTA :: kbts_language_enum.KBTS_LANGUAGE_FUTA;
    GA :: kbts_language_enum.KBTS_LANGUAGE_GA;
    GAGAUZ :: kbts_language_enum.KBTS_LANGUAGE_GAGAUZ;
    GALICIAN :: kbts_language_enum.KBTS_LANGUAGE_GALICIAN;
    GANDA :: kbts_language_enum.KBTS_LANGUAGE_GANDA;
    GARHWALI :: kbts_language_enum.KBTS_LANGUAGE_GARHWALI;
    GARO :: kbts_language_enum.KBTS_LANGUAGE_GARO;
    GARSHUNI :: kbts_language_enum.KBTS_LANGUAGE_GARSHUNI;
    GEBA_KAREN :: kbts_language_enum.KBTS_LANGUAGE_GEBA_KAREN;
    GEEZ :: kbts_language_enum.KBTS_LANGUAGE_GEEZ;
    GEORGIAN :: kbts_language_enum.KBTS_LANGUAGE_GEORGIAN;
    GEPO :: kbts_language_enum.KBTS_LANGUAGE_GEPO;
    GERMAN :: kbts_language_enum.KBTS_LANGUAGE_GERMAN;
    GIKUYU :: kbts_language_enum.KBTS_LANGUAGE_GIKUYU;
    GILAKI :: kbts_language_enum.KBTS_LANGUAGE_GILAKI;
    GILBERTESE :: kbts_language_enum.KBTS_LANGUAGE_GILBERTESE;
    GILYAK :: kbts_language_enum.KBTS_LANGUAGE_GILYAK;
    GITHABUL :: kbts_language_enum.KBTS_LANGUAGE_GITHABUL;
    GOGO :: kbts_language_enum.KBTS_LANGUAGE_GOGO;
    GONDI :: kbts_language_enum.KBTS_LANGUAGE_GONDI;
    GREEK :: kbts_language_enum.KBTS_LANGUAGE_GREEK;
    GREENLANDIC :: kbts_language_enum.KBTS_LANGUAGE_GREENLANDIC;
    GUARANI :: kbts_language_enum.KBTS_LANGUAGE_GUARANI;
    GUINEA :: kbts_language_enum.KBTS_LANGUAGE_GUINEA;
    GUJARATI :: kbts_language_enum.KBTS_LANGUAGE_GUJARATI;
    GUMATJ :: kbts_language_enum.KBTS_LANGUAGE_GUMATJ;
    GUMUZ :: kbts_language_enum.KBTS_LANGUAGE_GUMUZ;
    GUPAPUYNGU :: kbts_language_enum.KBTS_LANGUAGE_GUPAPUYNGU;
    GUSII :: kbts_language_enum.KBTS_LANGUAGE_GUSII;
    HAIDA :: kbts_language_enum.KBTS_LANGUAGE_HAIDA;
    HAITIAN_CREOLE :: kbts_language_enum.KBTS_LANGUAGE_HAITIAN_CREOLE;
    HALKOMELEM :: kbts_language_enum.KBTS_LANGUAGE_HALKOMELEM;
    HAMMER_BANNA :: kbts_language_enum.KBTS_LANGUAGE_HAMMER_BANNA;
    HARARI :: kbts_language_enum.KBTS_LANGUAGE_HARARI;
    HARAUTI :: kbts_language_enum.KBTS_LANGUAGE_HARAUTI;
    HARYANVI :: kbts_language_enum.KBTS_LANGUAGE_HARYANVI;
    HAUSA :: kbts_language_enum.KBTS_LANGUAGE_HAUSA;
    HAVASUPAI_WALAPAI_YAVAPAI :: kbts_language_enum.KBTS_LANGUAGE_HAVASUPAI_WALAPAI_YAVAPAI;
    HAWAIIAN :: kbts_language_enum.KBTS_LANGUAGE_HAWAIIAN;
    HAYA :: kbts_language_enum.KBTS_LANGUAGE_HAYA;
    HAZARAGI :: kbts_language_enum.KBTS_LANGUAGE_HAZARAGI;
    HEBREW :: kbts_language_enum.KBTS_LANGUAGE_HEBREW;
    HEILTSUK :: kbts_language_enum.KBTS_LANGUAGE_HEILTSUK;
    HERERO :: kbts_language_enum.KBTS_LANGUAGE_HERERO;
    HIGH_MARI :: kbts_language_enum.KBTS_LANGUAGE_HIGH_MARI;
    HILIGAYNON :: kbts_language_enum.KBTS_LANGUAGE_HILIGAYNON;
    HINDI :: kbts_language_enum.KBTS_LANGUAGE_HINDI;
    HINDKO :: kbts_language_enum.KBTS_LANGUAGE_HINDKO;
    HIRI_MOTU :: kbts_language_enum.KBTS_LANGUAGE_HIRI_MOTU;
    HMONG :: kbts_language_enum.KBTS_LANGUAGE_HMONG;
    HMONG_DAW :: kbts_language_enum.KBTS_LANGUAGE_HMONG_DAW;
    HMONG_SHUAT :: kbts_language_enum.KBTS_LANGUAGE_HMONG_SHUAT;
    HO :: kbts_language_enum.KBTS_LANGUAGE_HO;
    HUNGARIAN :: kbts_language_enum.KBTS_LANGUAGE_HUNGARIAN;
    IBAN :: kbts_language_enum.KBTS_LANGUAGE_IBAN;
    IBIBIO :: kbts_language_enum.KBTS_LANGUAGE_IBIBIO;
    ICELANDIC :: kbts_language_enum.KBTS_LANGUAGE_ICELANDIC;
    IDO :: kbts_language_enum.KBTS_LANGUAGE_IDO;
    IGBO :: kbts_language_enum.KBTS_LANGUAGE_IGBO;
    IJO :: kbts_language_enum.KBTS_LANGUAGE_IJO;
    ILOKANO :: kbts_language_enum.KBTS_LANGUAGE_ILOKANO;
    INARI_SAMI :: kbts_language_enum.KBTS_LANGUAGE_INARI_SAMI;
    INDONESIAN :: kbts_language_enum.KBTS_LANGUAGE_INDONESIAN;
    INGUSH :: kbts_language_enum.KBTS_LANGUAGE_INGUSH;
    INTERLINGUA :: kbts_language_enum.KBTS_LANGUAGE_INTERLINGUA;
    INTERLINGUE :: kbts_language_enum.KBTS_LANGUAGE_INTERLINGUE;
    INUKTITUT :: kbts_language_enum.KBTS_LANGUAGE_INUKTITUT;
    INUPIAT :: kbts_language_enum.KBTS_LANGUAGE_INUPIAT;
    IPA_PHONETIC :: kbts_language_enum.KBTS_LANGUAGE_IPA_PHONETIC;
    IRISH :: kbts_language_enum.KBTS_LANGUAGE_IRISH;
    IRISH_TRADITIONAL :: kbts_language_enum.KBTS_LANGUAGE_IRISH_TRADITIONAL;
    IRULA :: kbts_language_enum.KBTS_LANGUAGE_IRULA;
    ITALIAN :: kbts_language_enum.KBTS_LANGUAGE_ITALIAN;
    JAMAICAN_CREOLE :: kbts_language_enum.KBTS_LANGUAGE_JAMAICAN_CREOLE;
    JAPANESE :: kbts_language_enum.KBTS_LANGUAGE_JAPANESE;
    JAVANESE :: kbts_language_enum.KBTS_LANGUAGE_JAVANESE;
    JENNU_KURUMA :: kbts_language_enum.KBTS_LANGUAGE_JENNU_KURUMA;
    JUDEO_TAT :: kbts_language_enum.KBTS_LANGUAGE_JUDEO_TAT;
    JULA :: kbts_language_enum.KBTS_LANGUAGE_JULA;
    KABARDIAN :: kbts_language_enum.KBTS_LANGUAGE_KABARDIAN;
    KABYLE :: kbts_language_enum.KBTS_LANGUAGE_KABYLE;
    KACHCHI :: kbts_language_enum.KBTS_LANGUAGE_KACHCHI;
    KADIWEU :: kbts_language_enum.KBTS_LANGUAGE_KADIWEU;
    KALENJIN :: kbts_language_enum.KBTS_LANGUAGE_KALENJIN;
    KALMYK :: kbts_language_enum.KBTS_LANGUAGE_KALMYK;
    KAMBA :: kbts_language_enum.KBTS_LANGUAGE_KAMBA;
    KANAUJI :: kbts_language_enum.KBTS_LANGUAGE_KANAUJI;
    KANNADA :: kbts_language_enum.KBTS_LANGUAGE_KANNADA;
    KANURI :: kbts_language_enum.KBTS_LANGUAGE_KANURI;
    KAQCHIKEL :: kbts_language_enum.KBTS_LANGUAGE_KAQCHIKEL;
    KARACHAY :: kbts_language_enum.KBTS_LANGUAGE_KARACHAY;
    KARAIM :: kbts_language_enum.KBTS_LANGUAGE_KARAIM;
    KARAKALPAK :: kbts_language_enum.KBTS_LANGUAGE_KARAKALPAK;
    KARELIAN :: kbts_language_enum.KBTS_LANGUAGE_KARELIAN;
    KAREN :: kbts_language_enum.KBTS_LANGUAGE_KAREN;
    KASHMIRI :: kbts_language_enum.KBTS_LANGUAGE_KASHMIRI;
    KASHUBIAN :: kbts_language_enum.KBTS_LANGUAGE_KASHUBIAN;
    KATE :: kbts_language_enum.KBTS_LANGUAGE_KATE;
    KAZAKH :: kbts_language_enum.KBTS_LANGUAGE_KAZAKH;
    KEBENA :: kbts_language_enum.KBTS_LANGUAGE_KEBENA;
    KEKCHI :: kbts_language_enum.KBTS_LANGUAGE_KEKCHI;
    KHAKASS :: kbts_language_enum.KBTS_LANGUAGE_KHAKASS;
    KHAMTI_SHAN :: kbts_language_enum.KBTS_LANGUAGE_KHAMTI_SHAN;
    KHAMYANG :: kbts_language_enum.KBTS_LANGUAGE_KHAMYANG;
    KHANTY_KAZIM :: kbts_language_enum.KBTS_LANGUAGE_KHANTY_KAZIM;
    KHANTY_SHURISHKAR :: kbts_language_enum.KBTS_LANGUAGE_KHANTY_SHURISHKAR;
    KHANTY_VAKHI :: kbts_language_enum.KBTS_LANGUAGE_KHANTY_VAKHI;
    KHASI :: kbts_language_enum.KBTS_LANGUAGE_KHASI;
    KHENGKHA :: kbts_language_enum.KBTS_LANGUAGE_KHENGKHA;
    KHINALUG :: kbts_language_enum.KBTS_LANGUAGE_KHINALUG;
    KHMER :: kbts_language_enum.KBTS_LANGUAGE_KHMER;
    KHORASANI_TURKIC :: kbts_language_enum.KBTS_LANGUAGE_KHORASANI_TURKIC;
    KHOWAR :: kbts_language_enum.KBTS_LANGUAGE_KHOWAR;
    KHUTSURI_GEORGIAN :: kbts_language_enum.KBTS_LANGUAGE_KHUTSURI_GEORGIAN;
    KICHE :: kbts_language_enum.KBTS_LANGUAGE_KICHE;
    KIKONGO :: kbts_language_enum.KBTS_LANGUAGE_KIKONGO;
    KILDIN_SAMI :: kbts_language_enum.KBTS_LANGUAGE_KILDIN_SAMI;
    KINYARWANDA :: kbts_language_enum.KBTS_LANGUAGE_KINYARWANDA;
    KIRMANJKI :: kbts_language_enum.KBTS_LANGUAGE_KIRMANJKI;
    KISII :: kbts_language_enum.KBTS_LANGUAGE_KISII;
    KITUBA :: kbts_language_enum.KBTS_LANGUAGE_KITUBA;
    KODAGU :: kbts_language_enum.KBTS_LANGUAGE_KODAGU;
    KOKNI :: kbts_language_enum.KBTS_LANGUAGE_KOKNI;
    KOMI :: kbts_language_enum.KBTS_LANGUAGE_KOMI;
    KOMI_PERMYAK :: kbts_language_enum.KBTS_LANGUAGE_KOMI_PERMYAK;
    KOMI_ZYRIAN :: kbts_language_enum.KBTS_LANGUAGE_KOMI_ZYRIAN;
    KOMO :: kbts_language_enum.KBTS_LANGUAGE_KOMO;
    KOMSO :: kbts_language_enum.KBTS_LANGUAGE_KOMSO;
    KONGO :: kbts_language_enum.KBTS_LANGUAGE_KONGO;
    KONKANI :: kbts_language_enum.KBTS_LANGUAGE_KONKANI;
    KOORETE :: kbts_language_enum.KBTS_LANGUAGE_KOORETE;
    KOREAN :: kbts_language_enum.KBTS_LANGUAGE_KOREAN;
    KOREAN_OLD_HANGUL :: kbts_language_enum.KBTS_LANGUAGE_KOREAN_OLD_HANGUL;
    KORYAK :: kbts_language_enum.KBTS_LANGUAGE_KORYAK;
    KOSRAEAN :: kbts_language_enum.KBTS_LANGUAGE_KOSRAEAN;
    KPELLE :: kbts_language_enum.KBTS_LANGUAGE_KPELLE;
    KPELLE_LIBERIA :: kbts_language_enum.KBTS_LANGUAGE_KPELLE_LIBERIA;
    KRIO :: kbts_language_enum.KBTS_LANGUAGE_KRIO;
    KRYMCHAK :: kbts_language_enum.KBTS_LANGUAGE_KRYMCHAK;
    KUANYAMA :: kbts_language_enum.KBTS_LANGUAGE_KUANYAMA;
    KUBE :: kbts_language_enum.KBTS_LANGUAGE_KUBE;
    KUI :: kbts_language_enum.KBTS_LANGUAGE_KUI;
    KULVI :: kbts_language_enum.KBTS_LANGUAGE_KULVI;
    KUMAONI :: kbts_language_enum.KBTS_LANGUAGE_KUMAONI;
    KUMYK :: kbts_language_enum.KBTS_LANGUAGE_KUMYK;
    KURDISH :: kbts_language_enum.KBTS_LANGUAGE_KURDISH;
    KURUKH :: kbts_language_enum.KBTS_LANGUAGE_KURUKH;
    KUY :: kbts_language_enum.KBTS_LANGUAGE_KUY;
    KWAKWALA :: kbts_language_enum.KBTS_LANGUAGE_KWAKWALA;
    KYRGYZ :: kbts_language_enum.KBTS_LANGUAGE_KYRGYZ;
    L_CREE :: kbts_language_enum.KBTS_LANGUAGE_L_CREE;
    LADAKHI :: kbts_language_enum.KBTS_LANGUAGE_LADAKHI;
    LADIN :: kbts_language_enum.KBTS_LANGUAGE_LADIN;
    LADINO :: kbts_language_enum.KBTS_LANGUAGE_LADINO;
    LAHULI :: kbts_language_enum.KBTS_LANGUAGE_LAHULI;
    LAK :: kbts_language_enum.KBTS_LANGUAGE_LAK;
    LAKI :: kbts_language_enum.KBTS_LANGUAGE_LAKI;
    LAMBANI :: kbts_language_enum.KBTS_LANGUAGE_LAMBANI;
    LAMPUNG :: kbts_language_enum.KBTS_LANGUAGE_LAMPUNG;
    LAO :: kbts_language_enum.KBTS_LANGUAGE_LAO;
    LATIN :: kbts_language_enum.KBTS_LANGUAGE_LATIN;
    LATVIAN :: kbts_language_enum.KBTS_LANGUAGE_LATVIAN;
    LAZ :: kbts_language_enum.KBTS_LANGUAGE_LAZ;
    LELEMI :: kbts_language_enum.KBTS_LANGUAGE_LELEMI;
    LEZGI :: kbts_language_enum.KBTS_LANGUAGE_LEZGI;
    LIGURIAN :: kbts_language_enum.KBTS_LANGUAGE_LIGURIAN;
    LIMBU :: kbts_language_enum.KBTS_LANGUAGE_LIMBU;
    LIMBURGISH :: kbts_language_enum.KBTS_LANGUAGE_LIMBURGISH;
    LINGALA :: kbts_language_enum.KBTS_LANGUAGE_LINGALA;
    LIPO :: kbts_language_enum.KBTS_LANGUAGE_LIPO;
    LISU :: kbts_language_enum.KBTS_LANGUAGE_LISU;
    LITHUANIAN :: kbts_language_enum.KBTS_LANGUAGE_LITHUANIAN;
    LIV :: kbts_language_enum.KBTS_LANGUAGE_LIV;
    LOJBAN :: kbts_language_enum.KBTS_LANGUAGE_LOJBAN;
    LOMA :: kbts_language_enum.KBTS_LANGUAGE_LOMA;
    LOMBARD :: kbts_language_enum.KBTS_LANGUAGE_LOMBARD;
    LOMWE :: kbts_language_enum.KBTS_LANGUAGE_LOMWE;
    LOW_MARI :: kbts_language_enum.KBTS_LANGUAGE_LOW_MARI;
    LOW_SAXON :: kbts_language_enum.KBTS_LANGUAGE_LOW_SAXON;
    LOWER_SORBIAN :: kbts_language_enum.KBTS_LANGUAGE_LOWER_SORBIAN;
    LU :: kbts_language_enum.KBTS_LANGUAGE_LU;
    LUBA_KATANGA :: kbts_language_enum.KBTS_LANGUAGE_LUBA_KATANGA;
    LUBA_LULUA :: kbts_language_enum.KBTS_LANGUAGE_LUBA_LULUA;
    LULE_SAMI :: kbts_language_enum.KBTS_LANGUAGE_LULE_SAMI;
    LUO :: kbts_language_enum.KBTS_LANGUAGE_LUO;
    LURI :: kbts_language_enum.KBTS_LANGUAGE_LURI;
    LUSHOOTSEED :: kbts_language_enum.KBTS_LANGUAGE_LUSHOOTSEED;
    LUXEMBOURGISH :: kbts_language_enum.KBTS_LANGUAGE_LUXEMBOURGISH;
    LUYIA :: kbts_language_enum.KBTS_LANGUAGE_LUYIA;
    MACEDONIAN :: kbts_language_enum.KBTS_LANGUAGE_MACEDONIAN;
    MADURA :: kbts_language_enum.KBTS_LANGUAGE_MADURA;
    MAGAHI :: kbts_language_enum.KBTS_LANGUAGE_MAGAHI;
    MAITHILI :: kbts_language_enum.KBTS_LANGUAGE_MAITHILI;
    MAJANG :: kbts_language_enum.KBTS_LANGUAGE_MAJANG;
    MAKASAR :: kbts_language_enum.KBTS_LANGUAGE_MAKASAR;
    MAKHUWA :: kbts_language_enum.KBTS_LANGUAGE_MAKHUWA;
    MAKONDE :: kbts_language_enum.KBTS_LANGUAGE_MAKONDE;
    MALAGASY :: kbts_language_enum.KBTS_LANGUAGE_MALAGASY;
    MALAY :: kbts_language_enum.KBTS_LANGUAGE_MALAY;
    MALAYALAM :: kbts_language_enum.KBTS_LANGUAGE_MALAYALAM;
    MALAYALAM_REFORMED :: kbts_language_enum.KBTS_LANGUAGE_MALAYALAM_REFORMED;
    MALE :: kbts_language_enum.KBTS_LANGUAGE_MALE;
    MALINKE :: kbts_language_enum.KBTS_LANGUAGE_MALINKE;
    MALTESE :: kbts_language_enum.KBTS_LANGUAGE_MALTESE;
    MAM :: kbts_language_enum.KBTS_LANGUAGE_MAM;
    MANCHU :: kbts_language_enum.KBTS_LANGUAGE_MANCHU;
    MANDAR :: kbts_language_enum.KBTS_LANGUAGE_MANDAR;
    MANDINKA :: kbts_language_enum.KBTS_LANGUAGE_MANDINKA;
    MANINKA :: kbts_language_enum.KBTS_LANGUAGE_MANINKA;
    MANIPURI :: kbts_language_enum.KBTS_LANGUAGE_MANIPURI;
    MANO :: kbts_language_enum.KBTS_LANGUAGE_MANO;
    MANSI :: kbts_language_enum.KBTS_LANGUAGE_MANSI;
    MANX :: kbts_language_enum.KBTS_LANGUAGE_MANX;
    MAORI :: kbts_language_enum.KBTS_LANGUAGE_MAORI;
    MAPUDUNGUN :: kbts_language_enum.KBTS_LANGUAGE_MAPUDUNGUN;
    MARATHI :: kbts_language_enum.KBTS_LANGUAGE_MARATHI;
    MARSHALLESE :: kbts_language_enum.KBTS_LANGUAGE_MARSHALLESE;
    MARWARI :: kbts_language_enum.KBTS_LANGUAGE_MARWARI;
    MAYAN :: kbts_language_enum.KBTS_LANGUAGE_MAYAN;
    MAZANDERANI :: kbts_language_enum.KBTS_LANGUAGE_MAZANDERANI;
    MBEMBE_TIGON :: kbts_language_enum.KBTS_LANGUAGE_MBEMBE_TIGON;
    MBO :: kbts_language_enum.KBTS_LANGUAGE_MBO;
    MBUNDU :: kbts_language_enum.KBTS_LANGUAGE_MBUNDU;
    MEDUMBA :: kbts_language_enum.KBTS_LANGUAGE_MEDUMBA;
    MEEN :: kbts_language_enum.KBTS_LANGUAGE_MEEN;
    MENDE :: kbts_language_enum.KBTS_LANGUAGE_MENDE;
    MERU :: kbts_language_enum.KBTS_LANGUAGE_MERU;
    MEWATI :: kbts_language_enum.KBTS_LANGUAGE_MEWATI;
    MINANGKABAU :: kbts_language_enum.KBTS_LANGUAGE_MINANGKABAU;
    MINJANGBAL :: kbts_language_enum.KBTS_LANGUAGE_MINJANGBAL;
    MIRANDESE :: kbts_language_enum.KBTS_LANGUAGE_MIRANDESE;
    MIZO :: kbts_language_enum.KBTS_LANGUAGE_MIZO;
    MOHAWK :: kbts_language_enum.KBTS_LANGUAGE_MOHAWK;
    MOKSHA :: kbts_language_enum.KBTS_LANGUAGE_MOKSHA;
    MOLDAVIAN :: kbts_language_enum.KBTS_LANGUAGE_MOLDAVIAN;
    MON :: kbts_language_enum.KBTS_LANGUAGE_MON;
    MONGOLIAN :: kbts_language_enum.KBTS_LANGUAGE_MONGOLIAN;
    MOOSE_CREE :: kbts_language_enum.KBTS_LANGUAGE_MOOSE_CREE;
    MORISYEN :: kbts_language_enum.KBTS_LANGUAGE_MORISYEN;
    MOROCCAN :: kbts_language_enum.KBTS_LANGUAGE_MOROCCAN;
    MOSSI :: kbts_language_enum.KBTS_LANGUAGE_MOSSI;
    MUNDARI :: kbts_language_enum.KBTS_LANGUAGE_MUNDARI;
    MUSCOGEE :: kbts_language_enum.KBTS_LANGUAGE_MUSCOGEE;
    N_CREE :: kbts_language_enum.KBTS_LANGUAGE_N_CREE;
    NAGA_ASSAMESE :: kbts_language_enum.KBTS_LANGUAGE_NAGA_ASSAMESE;
    NAGARI :: kbts_language_enum.KBTS_LANGUAGE_NAGARI;
    NAHUATL :: kbts_language_enum.KBTS_LANGUAGE_NAHUATL;
    NANAI :: kbts_language_enum.KBTS_LANGUAGE_NANAI;
    NASKAPI :: kbts_language_enum.KBTS_LANGUAGE_NASKAPI;
    NAURUAN :: kbts_language_enum.KBTS_LANGUAGE_NAURUAN;
    NAVAJO :: kbts_language_enum.KBTS_LANGUAGE_NAVAJO;
    NDAU :: kbts_language_enum.KBTS_LANGUAGE_NDAU;
    NDEBELE :: kbts_language_enum.KBTS_LANGUAGE_NDEBELE;
    NDONGA :: kbts_language_enum.KBTS_LANGUAGE_NDONGA;
    NEAPOLITAN :: kbts_language_enum.KBTS_LANGUAGE_NEAPOLITAN;
    NEPALI :: kbts_language_enum.KBTS_LANGUAGE_NEPALI;
    NEWARI :: kbts_language_enum.KBTS_LANGUAGE_NEWARI;
    NGBAKA :: kbts_language_enum.KBTS_LANGUAGE_NGBAKA;
    NIGERIAN_FULFULDE :: kbts_language_enum.KBTS_LANGUAGE_NIGERIAN_FULFULDE;
    NIMADI :: kbts_language_enum.KBTS_LANGUAGE_NIMADI;
    NISI :: kbts_language_enum.KBTS_LANGUAGE_NISI;
    NIUEAN :: kbts_language_enum.KBTS_LANGUAGE_NIUEAN;
    NKO :: kbts_language_enum.KBTS_LANGUAGE_NKO;
    NOGAI :: kbts_language_enum.KBTS_LANGUAGE_NOGAI;
    NORFOLK :: kbts_language_enum.KBTS_LANGUAGE_NORFOLK;
    NORTH_SLAVEY :: kbts_language_enum.KBTS_LANGUAGE_NORTH_SLAVEY;
    NORTHERN_EMBERA :: kbts_language_enum.KBTS_LANGUAGE_NORTHERN_EMBERA;
    NORTHERN_SAMI :: kbts_language_enum.KBTS_LANGUAGE_NORTHERN_SAMI;
    NORTHERN_SOTHO :: kbts_language_enum.KBTS_LANGUAGE_NORTHERN_SOTHO;
    NORTHERN_TAI :: kbts_language_enum.KBTS_LANGUAGE_NORTHERN_TAI;
    NORWAY_HOUSE_CREE :: kbts_language_enum.KBTS_LANGUAGE_NORWAY_HOUSE_CREE;
    NORWEGIAN :: kbts_language_enum.KBTS_LANGUAGE_NORWEGIAN;
    NORWEGIAN_NYNORSK :: kbts_language_enum.KBTS_LANGUAGE_NORWEGIAN_NYNORSK;
    NOVIAL :: kbts_language_enum.KBTS_LANGUAGE_NOVIAL;
    NUMANGGANG :: kbts_language_enum.KBTS_LANGUAGE_NUMANGGANG;
    NUNAVIK_INUKTITUT :: kbts_language_enum.KBTS_LANGUAGE_NUNAVIK_INUKTITUT;
    NUU_CHAH_NULTH :: kbts_language_enum.KBTS_LANGUAGE_NUU_CHAH_NULTH;
    NYAMWEZI :: kbts_language_enum.KBTS_LANGUAGE_NYAMWEZI;
    NYANKOLE :: kbts_language_enum.KBTS_LANGUAGE_NYANKOLE;
    OCCITAN :: kbts_language_enum.KBTS_LANGUAGE_OCCITAN;
    ODIA :: kbts_language_enum.KBTS_LANGUAGE_ODIA;
    OJI_CREE :: kbts_language_enum.KBTS_LANGUAGE_OJI_CREE;
    OJIBWAY :: kbts_language_enum.KBTS_LANGUAGE_OJIBWAY;
    OLD_IRISH :: kbts_language_enum.KBTS_LANGUAGE_OLD_IRISH;
    OLD_JAVANESE :: kbts_language_enum.KBTS_LANGUAGE_OLD_JAVANESE;
    ONEIDA :: kbts_language_enum.KBTS_LANGUAGE_ONEIDA;
    ONONDAGA :: kbts_language_enum.KBTS_LANGUAGE_ONONDAGA;
    OROMO :: kbts_language_enum.KBTS_LANGUAGE_OROMO;
    OSSETIAN :: kbts_language_enum.KBTS_LANGUAGE_OSSETIAN;
    PA_O_KAREN :: kbts_language_enum.KBTS_LANGUAGE_PA_O_KAREN;
    PALAUAN :: kbts_language_enum.KBTS_LANGUAGE_PALAUAN;
    PALAUNG :: kbts_language_enum.KBTS_LANGUAGE_PALAUNG;
    PALESTINIAN_ARAMAIC :: kbts_language_enum.KBTS_LANGUAGE_PALESTINIAN_ARAMAIC;
    PALI :: kbts_language_enum.KBTS_LANGUAGE_PALI;
    PALPA :: kbts_language_enum.KBTS_LANGUAGE_PALPA;
    PAMPANGAN :: kbts_language_enum.KBTS_LANGUAGE_PAMPANGAN;
    PANGASINAN :: kbts_language_enum.KBTS_LANGUAGE_PANGASINAN;
    PAPIAMENTU :: kbts_language_enum.KBTS_LANGUAGE_PAPIAMENTU;
    PASHTO :: kbts_language_enum.KBTS_LANGUAGE_PASHTO;
    PATTANI_MALAY :: kbts_language_enum.KBTS_LANGUAGE_PATTANI_MALAY;
    PENNSYLVANIA_GERMAN :: kbts_language_enum.KBTS_LANGUAGE_PENNSYLVANIA_GERMAN;
    PERSIAN :: kbts_language_enum.KBTS_LANGUAGE_PERSIAN;
    PHAKE :: kbts_language_enum.KBTS_LANGUAGE_PHAKE;
    PICARD :: kbts_language_enum.KBTS_LANGUAGE_PICARD;
    PIEMONTESE :: kbts_language_enum.KBTS_LANGUAGE_PIEMONTESE;
    PILAGA :: kbts_language_enum.KBTS_LANGUAGE_PILAGA;
    PITE_SAMI :: kbts_language_enum.KBTS_LANGUAGE_PITE_SAMI;
    POCOMCHI :: kbts_language_enum.KBTS_LANGUAGE_POCOMCHI;
    POHNPEIAN :: kbts_language_enum.KBTS_LANGUAGE_POHNPEIAN;
    POLISH :: kbts_language_enum.KBTS_LANGUAGE_POLISH;
    POLYTONIC_GREEK :: kbts_language_enum.KBTS_LANGUAGE_POLYTONIC_GREEK;
    PORTUGUESE :: kbts_language_enum.KBTS_LANGUAGE_PORTUGUESE;
    PROVENCAL :: kbts_language_enum.KBTS_LANGUAGE_PROVENCAL;
    PUNJABI :: kbts_language_enum.KBTS_LANGUAGE_PUNJABI;
    QUECHUA :: kbts_language_enum.KBTS_LANGUAGE_QUECHUA;
    QUECHUA_BOLIVIA :: kbts_language_enum.KBTS_LANGUAGE_QUECHUA_BOLIVIA;
    QUECHUA_ECUADOR :: kbts_language_enum.KBTS_LANGUAGE_QUECHUA_ECUADOR;
    QUECHUA_PERU :: kbts_language_enum.KBTS_LANGUAGE_QUECHUA_PERU;
    R_CREE :: kbts_language_enum.KBTS_LANGUAGE_R_CREE;
    RAJASTHANI :: kbts_language_enum.KBTS_LANGUAGE_RAJASTHANI;
    RAKHINE :: kbts_language_enum.KBTS_LANGUAGE_RAKHINE;
    RAROTONGAN :: kbts_language_enum.KBTS_LANGUAGE_RAROTONGAN;
    REJANG :: kbts_language_enum.KBTS_LANGUAGE_REJANG;
    RIANG :: kbts_language_enum.KBTS_LANGUAGE_RIANG;
    RIPUARIAN :: kbts_language_enum.KBTS_LANGUAGE_RIPUARIAN;
    RITARUNGO :: kbts_language_enum.KBTS_LANGUAGE_RITARUNGO;
    ROHINGYA :: kbts_language_enum.KBTS_LANGUAGE_ROHINGYA;
    ROMANIAN :: kbts_language_enum.KBTS_LANGUAGE_ROMANIAN;
    ROMANSH :: kbts_language_enum.KBTS_LANGUAGE_ROMANSH;
    ROMANY :: kbts_language_enum.KBTS_LANGUAGE_ROMANY;
    ROTUMAN :: kbts_language_enum.KBTS_LANGUAGE_ROTUMAN;
    RUNDI :: kbts_language_enum.KBTS_LANGUAGE_RUNDI;
    RUSSIAN :: kbts_language_enum.KBTS_LANGUAGE_RUSSIAN;
    RUSSIAN_BURIAT :: kbts_language_enum.KBTS_LANGUAGE_RUSSIAN_BURIAT;
    RUSYN :: kbts_language_enum.KBTS_LANGUAGE_RUSYN;
    SADRI :: kbts_language_enum.KBTS_LANGUAGE_SADRI;
    SAKHA :: kbts_language_enum.KBTS_LANGUAGE_SAKHA;
    SAMOAN :: kbts_language_enum.KBTS_LANGUAGE_SAMOAN;
    SAMOGITIAN :: kbts_language_enum.KBTS_LANGUAGE_SAMOGITIAN;
    SAN_BLAS_KUNA :: kbts_language_enum.KBTS_LANGUAGE_SAN_BLAS_KUNA;
    SANGO :: kbts_language_enum.KBTS_LANGUAGE_SANGO;
    SANSKRIT :: kbts_language_enum.KBTS_LANGUAGE_SANSKRIT;
    SANTALI :: kbts_language_enum.KBTS_LANGUAGE_SANTALI;
    SARAIKI :: kbts_language_enum.KBTS_LANGUAGE_SARAIKI;
    SARDINIAN :: kbts_language_enum.KBTS_LANGUAGE_SARDINIAN;
    SASAK :: kbts_language_enum.KBTS_LANGUAGE_SASAK;
    SATERLAND_FRISIAN :: kbts_language_enum.KBTS_LANGUAGE_SATERLAND_FRISIAN;
    SAYISI :: kbts_language_enum.KBTS_LANGUAGE_SAYISI;
    SCOTS :: kbts_language_enum.KBTS_LANGUAGE_SCOTS;
    SCOTTISH_GAELIC :: kbts_language_enum.KBTS_LANGUAGE_SCOTTISH_GAELIC;
    SEKOTA :: kbts_language_enum.KBTS_LANGUAGE_SEKOTA;
    SELKUP :: kbts_language_enum.KBTS_LANGUAGE_SELKUP;
    SENA :: kbts_language_enum.KBTS_LANGUAGE_SENA;
    SENECA :: kbts_language_enum.KBTS_LANGUAGE_SENECA;
    SERBIAN :: kbts_language_enum.KBTS_LANGUAGE_SERBIAN;
    SERER :: kbts_language_enum.KBTS_LANGUAGE_SERER;
    SGAW_KAREN :: kbts_language_enum.KBTS_LANGUAGE_SGAW_KAREN;
    SHAN :: kbts_language_enum.KBTS_LANGUAGE_SHAN;
    SHONA :: kbts_language_enum.KBTS_LANGUAGE_SHONA;
    SIBE :: kbts_language_enum.KBTS_LANGUAGE_SIBE;
    SICILIAN :: kbts_language_enum.KBTS_LANGUAGE_SICILIAN;
    SIDAMO :: kbts_language_enum.KBTS_LANGUAGE_SIDAMO;
    SILESIAN :: kbts_language_enum.KBTS_LANGUAGE_SILESIAN;
    SILTE_GURAGE :: kbts_language_enum.KBTS_LANGUAGE_SILTE_GURAGE;
    SINDHI :: kbts_language_enum.KBTS_LANGUAGE_SINDHI;
    SINHALA :: kbts_language_enum.KBTS_LANGUAGE_SINHALA;
    SKOLT_SAMI :: kbts_language_enum.KBTS_LANGUAGE_SKOLT_SAMI;
    SLAVEY :: kbts_language_enum.KBTS_LANGUAGE_SLAVEY;
    SLOVAK :: kbts_language_enum.KBTS_LANGUAGE_SLOVAK;
    SLOVENIAN :: kbts_language_enum.KBTS_LANGUAGE_SLOVENIAN;
    SMALL_FLOWERY_MIAO :: kbts_language_enum.KBTS_LANGUAGE_SMALL_FLOWERY_MIAO;
    SODO_GURAGE :: kbts_language_enum.KBTS_LANGUAGE_SODO_GURAGE;
    SOGA :: kbts_language_enum.KBTS_LANGUAGE_SOGA;
    SOMALI :: kbts_language_enum.KBTS_LANGUAGE_SOMALI;
    SONGE :: kbts_language_enum.KBTS_LANGUAGE_SONGE;
    SONINKE :: kbts_language_enum.KBTS_LANGUAGE_SONINKE;
    SOUTH_SLAVEY :: kbts_language_enum.KBTS_LANGUAGE_SOUTH_SLAVEY;
    SOUTHERN_KIWAI :: kbts_language_enum.KBTS_LANGUAGE_SOUTHERN_KIWAI;
    SOUTHERN_SAMI :: kbts_language_enum.KBTS_LANGUAGE_SOUTHERN_SAMI;
    SOUTHERN_SOTHO :: kbts_language_enum.KBTS_LANGUAGE_SOUTHERN_SOTHO;
    SPANISH :: kbts_language_enum.KBTS_LANGUAGE_SPANISH;
    STANDARD_MOROCCAN_TAMAZIGHT :: kbts_language_enum.KBTS_LANGUAGE_STANDARD_MOROCCAN_TAMAZIGHT;
    STRAITS_SALISH :: kbts_language_enum.KBTS_LANGUAGE_STRAITS_SALISH;
    SUKUMA :: kbts_language_enum.KBTS_LANGUAGE_SUKUMA;
    SUNDANESE :: kbts_language_enum.KBTS_LANGUAGE_SUNDANESE;
    SURI :: kbts_language_enum.KBTS_LANGUAGE_SURI;
    SUTU :: kbts_language_enum.KBTS_LANGUAGE_SUTU;
    SVAN :: kbts_language_enum.KBTS_LANGUAGE_SVAN;
    SWADAYA_ARAMAIC :: kbts_language_enum.KBTS_LANGUAGE_SWADAYA_ARAMAIC;
    SWAHILI :: kbts_language_enum.KBTS_LANGUAGE_SWAHILI;
    SWATI :: kbts_language_enum.KBTS_LANGUAGE_SWATI;
    SWEDISH :: kbts_language_enum.KBTS_LANGUAGE_SWEDISH;
    SYLHETI :: kbts_language_enum.KBTS_LANGUAGE_SYLHETI;
    SYRIAC :: kbts_language_enum.KBTS_LANGUAGE_SYRIAC;
    SYRIAC_EASTERN :: kbts_language_enum.KBTS_LANGUAGE_SYRIAC_EASTERN;
    SYRIAC_ESTRANGELA :: kbts_language_enum.KBTS_LANGUAGE_SYRIAC_ESTRANGELA;
    SYRIAC_WESTERN :: kbts_language_enum.KBTS_LANGUAGE_SYRIAC_WESTERN;
    TABASARAN :: kbts_language_enum.KBTS_LANGUAGE_TABASARAN;
    TACHELHIT :: kbts_language_enum.KBTS_LANGUAGE_TACHELHIT;
    TAGALOG :: kbts_language_enum.KBTS_LANGUAGE_TAGALOG;
    TAHAGGART_TAMAHAQ :: kbts_language_enum.KBTS_LANGUAGE_TAHAGGART_TAMAHAQ;
    TAHITIAN :: kbts_language_enum.KBTS_LANGUAGE_TAHITIAN;
    TAI_LAING :: kbts_language_enum.KBTS_LANGUAGE_TAI_LAING;
    TAJIKI :: kbts_language_enum.KBTS_LANGUAGE_TAJIKI;
    TALYSH :: kbts_language_enum.KBTS_LANGUAGE_TALYSH;
    TAMASHEK :: kbts_language_enum.KBTS_LANGUAGE_TAMASHEK;
    TAMASHEQ :: kbts_language_enum.KBTS_LANGUAGE_TAMASHEQ;
    TAMAZIGHT :: kbts_language_enum.KBTS_LANGUAGE_TAMAZIGHT;
    TAMIL :: kbts_language_enum.KBTS_LANGUAGE_TAMIL;
    TARIFIT :: kbts_language_enum.KBTS_LANGUAGE_TARIFIT;
    TATAR :: kbts_language_enum.KBTS_LANGUAGE_TATAR;
    TAWALLAMMAT_TAMAJAQ :: kbts_language_enum.KBTS_LANGUAGE_TAWALLAMMAT_TAMAJAQ;
    TAY :: kbts_language_enum.KBTS_LANGUAGE_TAY;
    TAYART_TAMAJEQ :: kbts_language_enum.KBTS_LANGUAGE_TAYART_TAMAJEQ;
    TELUGU :: kbts_language_enum.KBTS_LANGUAGE_TELUGU;
    TEMNE :: kbts_language_enum.KBTS_LANGUAGE_TEMNE;
    TETUM :: kbts_language_enum.KBTS_LANGUAGE_TETUM;
    TH_CREE :: kbts_language_enum.KBTS_LANGUAGE_TH_CREE;
    THAI :: kbts_language_enum.KBTS_LANGUAGE_THAI;
    THAILAND_MON :: kbts_language_enum.KBTS_LANGUAGE_THAILAND_MON;
    THOMPSON :: kbts_language_enum.KBTS_LANGUAGE_THOMPSON;
    TIBETAN :: kbts_language_enum.KBTS_LANGUAGE_TIBETAN;
    TIGRE :: kbts_language_enum.KBTS_LANGUAGE_TIGRE;
    TIGRINYA :: kbts_language_enum.KBTS_LANGUAGE_TIGRINYA;
    TIV :: kbts_language_enum.KBTS_LANGUAGE_TIV;
    TLINGIT :: kbts_language_enum.KBTS_LANGUAGE_TLINGIT;
    TOBO :: kbts_language_enum.KBTS_LANGUAGE_TOBO;
    TODO :: kbts_language_enum.KBTS_LANGUAGE_TODO;
    TOK_PISIN :: kbts_language_enum.KBTS_LANGUAGE_TOK_PISIN;
    TOMA :: kbts_language_enum.KBTS_LANGUAGE_TOMA;
    TONGA :: kbts_language_enum.KBTS_LANGUAGE_TONGA;
    TONGAN :: kbts_language_enum.KBTS_LANGUAGE_TONGAN;
    TORKI :: kbts_language_enum.KBTS_LANGUAGE_TORKI;
    TSHANGLA :: kbts_language_enum.KBTS_LANGUAGE_TSHANGLA;
    TSONGA :: kbts_language_enum.KBTS_LANGUAGE_TSONGA;
    TSWANA :: kbts_language_enum.KBTS_LANGUAGE_TSWANA;
    TULU :: kbts_language_enum.KBTS_LANGUAGE_TULU;
    TUMBUKA :: kbts_language_enum.KBTS_LANGUAGE_TUMBUKA;
    TUNDRA_ENETS :: kbts_language_enum.KBTS_LANGUAGE_TUNDRA_ENETS;
    TURKISH :: kbts_language_enum.KBTS_LANGUAGE_TURKISH;
    TURKMEN :: kbts_language_enum.KBTS_LANGUAGE_TURKMEN;
    TUROYO_ARAMAIC :: kbts_language_enum.KBTS_LANGUAGE_TUROYO_ARAMAIC;
    TUSCARORA :: kbts_language_enum.KBTS_LANGUAGE_TUSCARORA;
    TUVALU :: kbts_language_enum.KBTS_LANGUAGE_TUVALU;
    TUVIN :: kbts_language_enum.KBTS_LANGUAGE_TUVIN;
    TWI :: kbts_language_enum.KBTS_LANGUAGE_TWI;
    TZOTZIL :: kbts_language_enum.KBTS_LANGUAGE_TZOTZIL;
    UDI :: kbts_language_enum.KBTS_LANGUAGE_UDI;
    UDMURT :: kbts_language_enum.KBTS_LANGUAGE_UDMURT;
    UKRAINIAN :: kbts_language_enum.KBTS_LANGUAGE_UKRAINIAN;
    UMBUNDU :: kbts_language_enum.KBTS_LANGUAGE_UMBUNDU;
    UME_SAMI :: kbts_language_enum.KBTS_LANGUAGE_UME_SAMI;
    UPPER_SAXON :: kbts_language_enum.KBTS_LANGUAGE_UPPER_SAXON;
    UPPER_SORBIAN :: kbts_language_enum.KBTS_LANGUAGE_UPPER_SORBIAN;
    URALIC_PHONETIC :: kbts_language_enum.KBTS_LANGUAGE_URALIC_PHONETIC;
    URDU :: kbts_language_enum.KBTS_LANGUAGE_URDU;
    UYGHUR :: kbts_language_enum.KBTS_LANGUAGE_UYGHUR;
    UZBEK :: kbts_language_enum.KBTS_LANGUAGE_UZBEK;
    VENDA :: kbts_language_enum.KBTS_LANGUAGE_VENDA;
    VENETIAN :: kbts_language_enum.KBTS_LANGUAGE_VENETIAN;
    VIETNAMESE :: kbts_language_enum.KBTS_LANGUAGE_VIETNAMESE;
    VLAX_ROMANI :: kbts_language_enum.KBTS_LANGUAGE_VLAX_ROMANI;
    VOLAPUK :: kbts_language_enum.KBTS_LANGUAGE_VOLAPUK;
    VORO :: kbts_language_enum.KBTS_LANGUAGE_VORO;
    WA :: kbts_language_enum.KBTS_LANGUAGE_WA;
    WACI_GBE :: kbts_language_enum.KBTS_LANGUAGE_WACI_GBE;
    WAGDI :: kbts_language_enum.KBTS_LANGUAGE_WAGDI;
    WAKHI :: kbts_language_enum.KBTS_LANGUAGE_WAKHI;
    WALLOON :: kbts_language_enum.KBTS_LANGUAGE_WALLOON;
    WARAY_WARAY :: kbts_language_enum.KBTS_LANGUAGE_WARAY_WARAY;
    WAYANAD_CHETTI :: kbts_language_enum.KBTS_LANGUAGE_WAYANAD_CHETTI;
    WAYUU :: kbts_language_enum.KBTS_LANGUAGE_WAYUU;
    WELSH :: kbts_language_enum.KBTS_LANGUAGE_WELSH;
    WENDAT :: kbts_language_enum.KBTS_LANGUAGE_WENDAT;
    WEST_CREE :: kbts_language_enum.KBTS_LANGUAGE_WEST_CREE;
    WESTERN_CHAM :: kbts_language_enum.KBTS_LANGUAGE_WESTERN_CHAM;
    WESTERN_KAYAH :: kbts_language_enum.KBTS_LANGUAGE_WESTERN_KAYAH;
    WESTERN_PANJABI :: kbts_language_enum.KBTS_LANGUAGE_WESTERN_PANJABI;
    WESTERN_PWO_KAREN :: kbts_language_enum.KBTS_LANGUAGE_WESTERN_PWO_KAREN;
    WOLOF :: kbts_language_enum.KBTS_LANGUAGE_WOLOF;
    WOODS_CREE :: kbts_language_enum.KBTS_LANGUAGE_WOODS_CREE;
    WUDING_LUQUAN_YI :: kbts_language_enum.KBTS_LANGUAGE_WUDING_LUQUAN_YI;
    WYANDOT :: kbts_language_enum.KBTS_LANGUAGE_WYANDOT;
    XHOSA :: kbts_language_enum.KBTS_LANGUAGE_XHOSA;
    Y_CREE :: kbts_language_enum.KBTS_LANGUAGE_Y_CREE;
    YAO :: kbts_language_enum.KBTS_LANGUAGE_YAO;
    YAPESE :: kbts_language_enum.KBTS_LANGUAGE_YAPESE;
    YI_CLASSIC :: kbts_language_enum.KBTS_LANGUAGE_YI_CLASSIC;
    YI_MODERN :: kbts_language_enum.KBTS_LANGUAGE_YI_MODERN;
    YIDDISH :: kbts_language_enum.KBTS_LANGUAGE_YIDDISH;
    YORUBA :: kbts_language_enum.KBTS_LANGUAGE_YORUBA;
    ZAMBOANGA_CHAVACANO :: kbts_language_enum.KBTS_LANGUAGE_ZAMBOANGA_CHAVACANO;
    ZANDE :: kbts_language_enum.KBTS_LANGUAGE_ZANDE;
    ZARMA :: kbts_language_enum.KBTS_LANGUAGE_ZARMA;
    ZAZAKI :: kbts_language_enum.KBTS_LANGUAGE_ZAZAKI;
    ZEALANDIC :: kbts_language_enum.KBTS_LANGUAGE_ZEALANDIC;
    ZHUANG :: kbts_language_enum.KBTS_LANGUAGE_ZHUANG;
    ZULU :: kbts_language_enum.KBTS_LANGUAGE_ZULU;
};
// -1 in values means it should be inferred by forbear
Complete_Style :: struct {
    background: Background;

    color: Vector4;
    border_radius: float;
    border_color: Vector4;
    border_width: Border_Width;
    border_style: Border_Style;

    shadow: Shadow;

    font: *Font;
    language: Language;
    text_direction: Text_Direction;

    // Will do nothing if the font is not a variable font. If you don't have a variable font, you should use different fonts
    // for different weights.
    font_weight: u16;
    font_size: float;
    line_height: Line_Height;
    text_wrapping: Text_Wrapping;
    cursor: Cursor;

    overflow: Overflow;
    placement: Placement;
    z_index: u16 = U16_MAX;

    min_width: float = FLOAT32_NAN;
    max_width: float = FLOAT32_NAN;
    width: Sizing;
    max_height: float = FLOAT32_NAN;
    min_height: float = FLOAT32_NAN;
    height: Sizing;

    translate: Vector2;
    children_offset: Vector2;

    padding: Padding;
    margin: Margin;

    direction: Direction;
    x_justification: Alignment;
    y_justification: Alignment;
};

Base_Style :: struct {
    font: *Font;
    language: Language = .DONT_KNOW;
    text_direction: Text_Direction = .DONT_KNOW;
    color: Vector4 = Vector4.{ 1.0, 1.0, 1.0, 1.0 };
    font_size: float = 16.0;
    font_weight: u16 = 600;
    line_height: Line_Height = Line_Height.{ kind = .PERCENTAGE, percentage = 1.0 };
    text_wrapping: Text_Wrapping = .WORD;
    cursor: Cursor = .DEFAULT;
};

from :: (style: Complete_Style) -> Base_Style {
    return Base_Style.{
        font = style.font,
        language = style.language,
        text_direction = style.text_direction,
        color = style.color,
        font_size = style.font_size,
        font_weight = style.font_weight,
        line_height = style.line_height,
        text_wrapping = style.text_wrapping,
        cursor = style.cursor,
    };
}

Gradient_Stop :: struct {
    color: Vector4;
    // Position along the gradient in the [0, 1] range.
    position: float;
} #no_padding;
angle :: (degrees: float) -> Vector2 {
    radians := degrees * Math.PI / 180.0;
    return Vector2.{ x = Math.sin(radians), y = -Math.cos(radians)};
}
to_top :: () -> Vector2 { return Vector2.{ x = 0, y = -1 }; }
to_bottom :: () -> Vector2 { return Vector2.{ x = 0, y = 1 }; }
to_left :: () -> Vector2 { return Vector2.{ x = -1, y = 0 }; }
to_right :: () -> Vector2 { return Vector2.{ x = 1, y = 0 }; }
to_top_left :: () -> Vector2 { return Vector2.{ x = xx -Math.SQRTH, y = xx -Math.SQRTH }; }
to_top_right :: () -> Vector2 { return Vector2.{ x = xx Math.SQRTH, y = xx -Math.SQRTH }; }
to_bottom_left :: () -> Vector2 { return Vector2.{ x = xx -Math.SQRTH, y = xx Math.SQRTH }; }
to_bottom_right :: () -> Vector2 { return Vector2.{ x = xx Math.SQRTH, y = xx Math.SQRTH }; }
Linear_Gradient :: struct {
    // Stops define where each color sits along the gradient; positions are expected to be monotonically increasing within the
    // [0, 1] range.
    stops: []Gradient_Stop;
    // Which way the gradient flows. Defaults to left-to-right.
    direction: Vector2;
};

Background :: struct {
    Kind :: enum u8 {
        COLOR;
        // IMAGE;
        GRADIENT;
    };

    kind: Kind;
    union {
        // image: *Graphics.Image,
        color: Vector4;
        // A linear gradient across the element. Defaults to flowing left-to-right; set `direction` to change which way it runs.
        // See `Linear_Gradient`.
        gradient: Linear_Gradient;
    }
};
rgb :: (
    r: float,
    g: float,
    b: float
) -> Vector4 { return Vector4.{r / 255.0, g / 255.0, b / 255.0, 1.0}; }
rgba :: (r: float, g: float, b: float) -> Vector4 { return rgb(r, g, b); }
rgba :: (
    r: float,
    g: float,
    b: float,
    a: float
) -> Vector4 { return Vector4.{r / 255.0, g / 255.0, b / 255.0, a}; }
hex :: ($code: string) -> Vector4 {
    COLOR :: #run -> Vector4 {
        digits := code;
        if digits.count > 0 && digits[0] == #char "#" then advance(*digits);
        assert(   digits.count == 6
               || digits.count == 8, "hex: expected #RRGGBB or #RRGGBBAA, got \"%\"", code);
        channels := Vector4.{w = 1};
        for i: 0..digits.count / 2 - 1 {
            value := 0;
            for j: 0..1 {
                c := digits[i * 2 + j];
                if c >= #char "0" && c <= #char "9" value = value * 16 + c - #char "0";
                else if c >= #char "a" && c <= #char "f" value = value * 16 + c - #char "a" + 10;
                else if c >= #char "A" && c <= #char "F" value = value * 16 + c - #char "A" + 10;
                else assert(
                    false,
                    "hex: '%' is not a hexadecimal digit in \"%\"",
                    string.{1, *digits[i * 2 + j]},
                    code
                );
            }
            channels.component[i] = value / 255.0;
        }
        return channels;
    };
    return COLOR;
}
color :: (value: Vector4) -> Background { return Background.{ kind = .COLOR, color = value }; }
gradient :: (value: Linear_Gradient) -> Background { return Background.{ kind = .GRADIENT, gradient = value }; }

Corner :: enum u8 { TOP_LEFT; TOP_RIGHT; BOTTOM_LEFT; BOTTOM_RIGHT; };
Placement :: struct {
    Kind :: enum u8 { FLOW; FIXED; RELATIVE; };

    kind: Kind;
    corner: Corner;
    union {
        fixed: Vector2;
        relative: Vector2;
    }
};
flow :: () -> Placement { return Placement.{ kind = .FLOW }; }
fixed :: (
    value: Vector2,
    corner := Corner.TOP_LEFT
) -> Placement { return Placement.{ kind = .FIXED, corner = corner, fixed = value }; }
relative :: (
    value: Vector2,
    corner := Corner.TOP_LEFT
) -> Placement { return Placement.{ kind = .RELATIVE, corner = corner, relative = value }; }

UNSET :: 0xFF;
VECTOR2_NAN :: Vector2.{ x = FLOAT32_NAN, y = FLOAT32_NAN };
VECTOR4_NAN :: Vector4.{ x = FLOAT32_NAN, y = FLOAT32_NAN, z = FLOAT32_NAN, w = FLOAT32_NAN };
SIDES_NAN :: Sides.{ x = VECTOR2_NAN, y = VECTOR2_NAN };
Style :: struct {
    background: Background = Background.{ kind = UNSET };

    color: Vector4 = VECTOR4_NAN;
    border_radius: float = FLOAT32_NAN;
    border_color: Vector4 = VECTOR4_NAN;
    border_width: Border_Width = SIDES_NAN;
    border_style: Border_Style = UNSET;

    shadow: Shadow = Shadow.{
        offset = SIDES_NAN,
        blur_radius = FLOAT32_NAN,
        spread = FLOAT32_NAN,
        color = VECTOR4_NAN,
    };

    font: *Font;
    font_weight: u16 = 0;
    font_size: float = FLOAT32_NAN;
    line_height: Line_Height = Line_Height.{ kind = UNSET };
    text_wrapping: Text_Wrapping = UNSET;

    language: Language = UNSET;
    text_direction: Text_Direction = UNSET;

    cursor: Cursor = UNSET;

    overflow: Overflow = UNSET;
    placement: Placement = Placement.{ kind = UNSET };
    z_index: u16 = U16_MAX;

    min_width: float = FLOAT32_NAN;
    max_width: float = FLOAT32_NAN;
    width: Sizing = Sizing.{ kind = UNSET };
    min_height: float = FLOAT32_NAN;
    max_height: float = FLOAT32_NAN;
    height: Sizing = Sizing.{ kind = UNSET };

    translate: Vector2 = VECTOR2_NAN;
    children_offset: Vector2 = VECTOR2_NAN;

    padding: Padding = SIDES_NAN;
    margin: Margin = SIDES_NAN;

    x_justification: Alignment = UNSET;
    y_justification: Alignment = UNSET;
    direction: Direction = UNSET;
};

// TO-DO: support multiple overwriter values, like the common `cn` utility in web circles
overwrite :: (overwritten: Style, overwriter: Style) -> Style {
    result := overwriter;

    if result.background.kind == xx UNSET result.background = overwritten.background;

    if isnan(result.color.x) result.color = overwritten.color;
    if isnan(result.border_radius) result.border_radius = overwritten.border_radius;
    if isnan(result.border_color.x) result.border_color = overwritten.border_color;
    if isnan(result.border_width.x.x) result.border_width = overwritten.border_width;
    if result.border_style == xx UNSET result.border_style = overwritten.border_style;

    if isnan(result.shadow.blur_radius) result.shadow = overwritten.shadow;

    if result.font == null result.font = overwritten.font;
    if result.language == UNSET result.language = overwritten.language;
    if result.text_direction == UNSET result.text_direction = overwritten.text_direction;
    if result.font_weight == 0 result.font_weight = overwritten.font_weight;
    if isnan(result.font_size) result.font_size = overwritten.font_size;
    if result.line_height.kind == xx UNSET result.line_height = overwritten.line_height;
    if result.text_wrapping == xx UNSET result.text_wrapping = overwritten.text_wrapping;
    if result.cursor == xx UNSET result.cursor = overwritten.cursor;

    if result.overflow == xx UNSET result.overflow = overwritten.overflow;
    if result.placement.kind == xx UNSET result.placement = overwritten.placement;
    if result.z_index == U16_MAX result.z_index = overwritten.z_index;

    if isnan(result.min_width) result.min_width = overwritten.min_width;
    if isnan(result.max_width) result.max_width = overwritten.max_width;
    if result.width.kind == xx UNSET result.width = overwritten.width;
    if isnan(result.min_height) result.min_height = overwritten.min_height;
    if isnan(result.max_height) result.max_height = overwritten.max_height;
    if result.height.kind == xx UNSET result.height = overwritten.height;

    if isnan(result.translate.x) result.translate = overwritten.translate;
    if isnan(result.children_offset.x) result.children_offset = overwritten.children_offset;

    if isnan(result.padding.x.x) result.padding = overwritten.padding;
    if isnan(result.margin.x.x) result.margin = overwritten.margin;

    if result.x_justification == xx UNSET result.x_justification = overwritten.x_justification;
    if result.y_justification == xx UNSET result.y_justification = overwritten.y_justification;
    if result.direction == xx UNSET result.direction = overwritten.direction;

    return result;
}

complete_with :: (style: Style, base: Base_Style, out: *Complete_Style) {
    out.background = ifx style.background.kind == xx UNSET then Background.{ kind = .COLOR, color = make_vector4(0.0) } else style.background;

    out.color = ifx isnan(style.color.x) then base.color else style.color;

    out.border_radius = ifx isnan(style.border_radius) then 0.0 else style.border_radius;
    out.border_color = ifx isnan(style.border_color.x) then make_vector4(0.0) else style.border_color;
    out.border_width = ifx isnan(style.border_width.x.x) then all(0.0) else style.border_width;
    out.border_style = ifx style.border_style == xx UNSET then .SOLID else style.border_style;

    out.shadow = style.shadow;

    out.font = ifx style.font == null then base.font else style.font;
    out.language = ifx style.language == UNSET then base.language else style.language;
    out.text_direction = ifx style.text_direction == UNSET then base.text_direction else style.text_direction;
    out.font_weight = ifx style.font_weight == 0 then base.font_weight else style.font_weight;
    out.font_size = ifx isnan(style.font_size) then base.font_size else style.font_size;
    out.line_height = ifx style.line_height.kind == xx UNSET then base.line_height else style.line_height;
    out.text_wrapping = ifx style.text_wrapping == xx UNSET then base.text_wrapping else style.text_wrapping;
    out.cursor = ifx style.cursor == xx UNSET then base.cursor else style.cursor;

    out.overflow = ifx style.overflow == xx UNSET then .VISIBLE else style.overflow;
    out.placement = ifx style.placement.kind == xx UNSET then Placement.{ kind = .FLOW } else style.placement;
    out.z_index = style.z_index;

    out.min_width = style.min_width;
    out.max_width = style.max_width;
    out.width = ifx style.width.kind == xx UNSET then Sizing.{ kind = .FIT } else style.width;

    out.min_height = style.min_height;
    out.max_height = style.max_height;
    out.height = ifx style.height.kind == xx UNSET then Sizing.{ kind = .FIT } else style.height;

    out.translate = ifx isnan(style.translate.x) then make_vector2(0.0) else style.translate;
    out.children_offset = ifx isnan(style.children_offset.x) then make_vector2(0.0) else style.children_offset;

    out.padding = ifx isnan(style.padding.x.x) then all(0.0) else style.padding;
    out.margin = ifx isnan(style.margin.x.x) then all(0.0) else style.margin;

    out.direction = ifx style.direction == xx UNSET then .HORIZONTAL else style.direction;
    out.x_justification = ifx style.x_justification == xx UNSET then .START else style.x_justification;
    out.y_justification = ifx style.y_justification == xx UNSET then .START else style.y_justification;
}

Node :: struct {
    Kind :: enum u8 {
        ELEMENT; SCOPE;
    }
    kind: Kind = .ELEMENT;

    size: Vector2;
    position: Vector2;
    min_size: Vector2;
    max_size: Vector2 = Vector2.{FLOAT32_INFINITY, FLOAT32_INFINITY};
    z: u16;

    first_child: s64 = -1;
    last_child: s64 = -1;
    next_sibling: s64 = -1;
    previous_sibling: s64 = -1;
    parent: s64 = -1;
    shaping_run: Shaping_Run;
    glyph_positions: []Vector2;

    style: Complete_Style;

    content_size: Vector2;

    // Clipped rectangle inherited from ancestors that have constrained size with overflowing children.
    // Format: [x, y, width, height].
    // If NAN, no clipping is applied.
    clipping_rectangle: Vector4 = VECTOR4_NAN;
    state_offset: s64;
    state_size: s64;
    pool_slot: s64 = -1;
    key: u64;

    tree: *Node_Tree;
};
get_previous_node :: (specified_node_index: s64 = -1, include_scopes := false) -> *Node {
    using context.forbear;
    node_tree := node_trees[frame % 2];
    previous_node_tree := node_trees[1 - frame % 2];

    node_index := ifx specified_node_index == -1 then parent_index else specified_node_index;
    if !include_scopes && specified_node_index == -1 {
        node_index = get_parent_element_index();
    }
    if node_index != -1 {
        expected_key := node_tree[node_index].key;
        if     node_index < previous_node_tree.count
            && previous_node_tree[node_index].key == expected_key {
            return *previous_node_tree[node_index];
        } else {
            // I don't think we should sort these measurements by keys because that would be making the normal case
            // slower in favor of a case that should be rare as I expect things to be.
            //
            // TO-DO(depessimization): we should store the previous_index in open_element(), then look up based on that here.
            // There, if the indices don't match, we should iterate to find the index
            // TO-DO(optimization): we should store a contiguous array of the keys of the previous frame's node tree's keys
            for *previous_node: previous_node_tree {
                if previous_node.key == expected_key {
                    return previous_node;
                }
            }
            return null;
        }
    } else {
        return null;
    }
}
get_base_style :: () -> *Base_Style {
    return *context.forbear.base_style;
}
// Beware that this pointer might be come invalid if you define one more element
get_node :: (node_index: s64) -> *Node {
    using context.forbear;
    return *node_trees[frame % 2][node_index];
}
// Beware that this pointer might be come invalid if you define one more element
get_node :: () -> *Node {
    using context.forbear;
    parent_element_index := get_parent_element_index();
    if parent_element_index != -1 {
        return *node_trees[frame % 2][parent_element_index];
    } else {
        return null;
    }
}
more_efficient_pool_allocator_proc :: (
    mode: Allocator_Mode,
    requested_size: s64,
    old_size: s64,
    old_memory: *void,
    allocator_data: *void
) -> *void {
    pool := cast(*Flat_Pool) allocator_data;
    if mode == .RESIZE && cast(*u8) old_memory + old_size == pool.current_point {
        pool.current_point = old_memory;
        return get(pool, requested_size);
    }
    return flat_pool_allocator_proc(mode, requested_size, old_size, old_memory, allocator_data);
}
Pool_Slot :: struct {
    pool: Flat_Pool;
    allocator: Allocator;
    last_frame: s64;
    used: bool;
};
node_pool :: () -> Allocator {
    using context.forbear;
    assert(parent_index != -1, "node_pool() must be called from inside an element");
    node := *node_trees[frame % 2][parent_index];
    pool_slot := node.pool_slot;
    if pool_slot == -1 {
        previous_node := get_previous_node(include_scopes = true);
        if previous_node != null {
            pool_slot = previous_node.pool_slot;
        }
    }
    if pool_slot == -1 {
        for *slot: pool_slots.* {
            if !slot.used {
                pool_slot = it_index;
                if slot.pool.memory_base == null {
                    init(*slot.pool, 64 * 1024 * 1024);
                    slot.allocator.proc = more_efficient_pool_allocator_proc;
                    slot.allocator.data = *slot.pool;
                }
                slot.used = true;
                break;
            }
        }
    }
    if pool_slot == -1 {
        log_error(#string END
There are no more pool slots available (%). This means one of three things:
1) you have a bug in your code using more pools than you need;
2) you're abusing pools, and you should not;
3) we should increase our pool count to more than %.

If you think it is 3), get in touch with us to know if we should.
END, pool_slots.count, pool_slots.count);
        exit(-1);
    }
    node.pool_slot = pool_slot;
    pool_slots.*[node.pool_slot].last_frame = frame;
    return pool_slots.*[node.pool_slot].allocator;
}
state :: (initial_size: s64, initial: *void) -> *void, first_frame: bool {
    using context.forbear;

    assert(parent_index != -1, "state() must be called from inside an element");
    node := *node_trees[frame % 2][parent_index];
    if node.state_size == 0 {
        node.state_offset = state_used;
    }
    assert(node.state_offset + node.state_size == state_used, "call state() before any child element that uses state");
    size := (initial_size + 7) & ~7;
    if state_used + size > state_buffers.*[0].count {
        log_error("state buffer is full: % bytes used, % more requested", state_used, size);
        exit(-1);
    }

    result := *state_buffers.*[frame % 2][state_used];
    if initial memcpy(result, initial, initial_size);
    else memset(result, 0, initial_size);
    previous_node := get_previous_node(include_scopes = true);
    copy_forward := previous_node != null && node.state_size + size <= previous_node.state_size;
    if copy_forward {
        memcpy(
            result,
            *state_buffers.*[1 - frame % 2][previous_node.state_offset + node.state_size],
            initial_size
        );
    }
    node.state_size += size;
    state_used += size;
    return result, !copy_forward;
}
state :: ($T: Type, initial: T) -> *T, first_frame: bool {
    value := initial;
    is_resizable :: (T: Type) -> bool {
        info := cast(*Type_Info) T;
        return info.type == .ARRAY && (cast(*Type_Info_Array) info).array_type == .RESIZABLE;
    }
    #if #run is_resizable(T) {
        value.allocator = node_pool();
    }
    data, first_frame := state(size_of(T), *value);
    return cast(*T) data, first_frame;
}
state :: (initial: $T) -> *T, first_frame: bool {
    data, first_frame := state(T, initial);
    return data, first_frame;
}
state :: ($T: Type) -> *T, first_frame: bool {
    initial : T;
    data, first_frame := state(T, initial);
    return data, first_frame;
}


#if C_ABI {
    Easing :: #type (float) -> float #c_call;
} else {
    Easing :: #type (float) -> float;
}
use_transition :: (value: $T, duration: float, easing: Easing) -> T
#modify { return T == float || T == Vector2 || T == Vector3 || T == Vector4, "use_transition only supports float, Vector2, Vector3 and Vector4"; } {
    start := state(value);
    target := state(value);
    progress := state(1.0);

    progress.* = min(1.0, progress.* + context.forbear.delta_time / duration);
    current := start.* + (target.* - start.*) * easing(progress.*);

    retarget: bool;
    #if T == float {
        retarget = abs(value - target.*) > 0.0001;
    } else {
        retarget = Math.length(value - target.*) > 0.0001;
    }
    if retarget {
        start.* = current;
        target.* = value;
        progress.* = 0.0;
    }
    return current;
}
Spring_Config :: struct (T: Type) {
    stiffness: float;
    damping: float;
    mass: float;

    current: *T;
}
use_spring_transition :: (target: $T, config: Spring_Config(T)) -> T
#modify { return T == float || T == Vector2 || T == Vector3 || T == Vector4, "use_spring_transition only supports float, Vector2, Vector3 and Vector4"; } {
    value := config.current;
    if !value {
        value = state(target);
    }
    velocity := state(T);

    dt := context.forbear.delta_time;
    if dt != 0.0 {
        N :: size_of(T) / size_of(float);
        values := cast(*[N]float) value;
        velocities := cast(*[N]float) velocity;
        targets := cast(*[N]float) *target;
        for i: 0..N-1 {
            displacement := targets.*[i] - values.*[i];
            if     (displacement > 0.0 && velocities.*[i] < 0.0)
                || (displacement < 0.0 && velocities.*[i] > 0.0) {
                velocities.*[i] = 0.0;
            }
            acceleration := (  config.stiffness * displacement
                             - config.damping * velocities.*[i]) / config.mass;
            velocities.*[i] += acceleration * dt;
            values.*[i] += velocities.*[i] * dt;

            if abs(displacement) <= 0.0001 && abs(velocities.*[i]) <= 0.0001 {
                values.*[i] = targets.*[i];
                velocities.*[i] = 0.0;
            }
        }
    }
    return value.*;
}
Scrolling_State :: struct {
    offset: Vector2;
    effective_offset: Vector2;
}
use_scrolling :: () {
    scrolling_state := state(Scrolling_State);
    scrolling_container := get_node();
    if scrolling_container != null {
        scope(use_scrolling(scrolling_state));
        scrolling_container.style.children_offset = -scrolling_state.effective_offset;
    } else {
        log_error("use_scrolling won't work unless it receives a state itself, or is inside a node that's meant to be the scrolling container.");
    }
}
// TO-DO: This must be able to handle choosing between all nodes that can scroll to scroll only one
// of them.
//
// Besides only scrolling one of them, once one scrolling container is done with the scrolling and
// the user keeps scrolling in that direction, the scrolling should go to the next scrolling
// container with less "precedence".
use_scrolling :: (using state: *Scrolling_State) {
    if is_mouse_inside() {
        offset += get_scroll_delta();
    }
    node := get_node();
    previous_node := get_previous_node();
    limit_x := FLOAT32_NAN;
    limit_y := FLOAT32_NAN;
    if previous_node != null {
        limit_x = max(  previous_node.content_size.x
                      - previous_node.size.x
                      + node.style.padding.x.x
                      + node.style.padding.x.y, 0.0);
        limit_y = max(  previous_node.content_size.y
                      - previous_node.size.y
                      + node.style.padding.y.x
                      + node.style.padding.y.y, 0.0);
        offset = Vector2.{
            clamp(offset.x, 0, limit_x),
            clamp(offset.y, 0, limit_y),
        };
    }
    if is_precise_scrolling() {
        effective_offset = offset;
    } else {
        // TO-DO: even though this smooth transition is quite nice, we should provide some way to make a
        // transition that mimics what the given operating system does. Ideally, it should equate
        // completely.
        effective_offset = scope(use_spring_transition(offset, .{
            stiffness = 320.0,
            damping = 32.0,
            mass = 1.0,
            current = *effective_offset,
        }));
    }
    if !isnan(limit_x) {
        assert(!isnan(limit_y));
        effective_offset = Vector2.{
            clamp(effective_offset.x, 0, limit_x),
            clamp(effective_offset.y, 0, limit_y),
        };
    }
}
find_glyph_index_at_byte :: (glyphs: []Glyph, byte_index: s64) -> s64 {
    glyph_index := 0;
    while glyph_index < glyphs.count && glyphs[glyph_index].text_index < byte_index {
        glyph_index += 1;
    }
    return glyph_index;
}
word_surrounding :: (text: string, glyphs: []Glyph, byte_index: s64) -> start: s64, end: s64 {
    start, end: s64;
    if glyphs.count > 0 {
        first := min(find_glyph_index_at_byte(glyphs, byte_index), glyphs.count - 1);
        while first > 0 && !starts_word(glyphs[first]) { first -= 1; }

        last := first + 1;
        while last < glyphs.count && !starts_word(glyphs[last]) { last += 1; }

        start = glyphs[first].text_index;
        end = ifx last < glyphs.count then glyphs[last].text_index else text.count;
    }
    return start, end;
}
previous_grapheme :: (node: *Node, glyph_index: s64) -> s64 {
    previous := max(glyph_index - 1, 0);
    while previous > 0 && !starts_grapheme(node.shaping_run.glyphs[previous]) {
        previous -= 1;
    }
    return previous;
}
next_grapheme :: (node: *Node, glyph_index: s64) -> s64 {
    glyphs := node.shaping_run.glyphs;
    next := min(glyph_index + 1, glyphs.count);
    while  next < glyphs.count
        && (   !starts_grapheme(glyphs[next])
            // It can happen that glyphs get clustered to the same text index position during shaping.
            || glyphs[next].text_index == glyphs[glyph_index].text_index) {
        next += 1;
    }
    return next;
}
current_line_start :: (node: *Node, glyph_index: s64, upstream: bool) -> s64 {
    positions := node.glyph_positions;
    previous := glyph_index;
    if glyph_index < positions.count || !node.shaping_run.ends_with_hard_linebreak {
        last := min(glyph_index, positions.count - 1);
        upstream_index := last;
        if upstream && last > 0 {
            upstream_index -= 1;
        }
        while previous > 0 && positions[previous - 1].y == positions[upstream_index].y {
            previous -= 1;
        }
    }
    return previous;
}
current_line_end :: (node: *Node, glyph_index: s64, upstream: bool) -> s64 {
    positions := node.glyph_positions;
    next := glyph_index;
    upstream_index := glyph_index;
    if upstream && glyph_index > 0 {
        upstream_index -= 1;
    }
    while next < positions.count && positions[next].y == positions[upstream_index].y {
        next += 1;
    }
    return next;
}
cursor_from :: (node: *Node, glyph_index: s64) -> s64 {
    if glyph_index < node.shaping_run.glyphs.count {
        return node.shaping_run.glyphs[glyph_index].text_index;
    } else {
        return node.shaping_run.text.count;
    }
}
line_surrounding :: (node: *Node, cursor: s64, upstream: bool) -> start: s64, end: s64 {
    glyph_index := find_glyph_index_at_byte(node.shaping_run.glyphs, cursor);
    start, end: s64;
    start = current_line_start(node, glyph_index, upstream);
    end = current_line_end(node, glyph_index, upstream);
    start = cursor_from(node, start);
    end = cursor_from(node, end);
    return start, end;
}
previous_word_boundary :: (text: string, glyphs: []Glyph, cursor: s64) -> s64 {
    glyph_index := find_glyph_index_at_byte(glyphs, cursor);

    // TO-DO: Make this more generic. It should skip any non-word character.
    while  glyph_index > 0
        && is_space(text[glyphs[glyph_index - 1].text_index]) { glyph_index -= 1; }
    while glyph_index > 0 {
        glyph_index -= 1;
        if starts_word(glyphs[glyph_index]) then break;
    }
    if glyph_index > 0 {
        return glyphs[glyph_index].text_index;
    } else {
        return 0;
    }
}
next_word_boundary :: (text: string, glyphs: []Glyph, cursor: s64) -> s64 {
    glyph_index := find_glyph_index_at_byte(glyphs, cursor);

    // TO-DO: Make this more generic. It should skip any non-word character.
    while  glyph_index < glyphs.count
        && is_space(text[glyphs[glyph_index].text_index]) { glyph_index += 1; }
    if glyph_index < glyphs.count glyph_index += 1;
    while glyph_index < glyphs.count && !starts_word(glyphs[glyph_index]) { glyph_index += 1; }
    if glyph_index < glyphs.count {
        return glyphs[glyph_index].text_index;
    } else if glyph_index > 0 {
        return text.count;
    } else {
        return 0;
    }
}
// Despite the name, this returns an index into the original node's text.
find_grapheme_closest_to :: (node: *Node, position: Vector2) -> s64 {
    cursor := -1;
    if node != null {
        shaping_run := node.shaping_run;

        font_units_to_pixel := get_font_units_to_pixel(node.style.font, node.style.font_size);
        line_height := shaping_run.line_height * font_units_to_pixel;
        closest_distance: float;
        for glyph: shaping_run.glyphs {
            glyph_position := node.glyph_positions[it_index];
            // TO-DO: Is this y in the position, the top line of the glyph or is it the top of the
            // glyph?
            top_edge := node.position.y + glyph_position.y * font_units_to_pixel;
            bottom_edge := node.position.y + glyph_position.y * font_units_to_pixel + line_height;
            if top_edge < position.y && bottom_edge > position.y {
                left_edge := node.position.x + glyph_position.x * font_units_to_pixel;
                x_distance := Math.abs(left_edge - position.x);

                if starts_grapheme(glyph) && (cursor == -1 || x_distance < closest_distance) {
                    closest_distance = x_distance;
                    cursor = glyph.text_index;
                }
                if it_index == shaping_run.glyphs.count - 1 {
                    right_edge := left_edge + glyph.advance.x * font_units_to_pixel;
                    x_distance = Math.abs(right_edge - position.x);
                    if x_distance < closest_distance {
                        closest_distance = x_distance;
                        cursor = node.shaping_run.text.count;
                    }
                }
            }
        }
    }
    return cursor;
}
is_line_first_glyph :: (node: *Node, index: s64) -> bool {
    positions := node.glyph_positions;
    return index != positions.count && (index == 0 || positions[index - 1].y != positions[index].y);
}
is_line_last_glyph :: (node: *Node, index: s64) -> bool {
    positions := node.glyph_positions;
    return index == positions.count || positions[index].y != positions[index + 1].y;
}
find_cursor_position :: (node: *Node, cursor: s64, upstream: bool) -> Vector2 {
    position: Vector2;
    shaping_run := node.shaping_run;
    positions := node.glyph_positions;
    if shaping_run.glyphs.count > 0 {
        glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);
        if is_line_first_glyph(node, glyph_index) && glyph_index > 0 && upstream {
            position = node.glyph_positions[glyph_index - 1]
                     + shaping_run.glyphs[glyph_index - 1].advance;
        } else if glyph_index < shaping_run.glyphs.count {
            position = node.glyph_positions[glyph_index];
        } else if shaping_run.ends_with_hard_linebreak {
            position.y = peek(node.glyph_positions).y + shaping_run.line_height;
        } else {
            position = peek(node.glyph_positions) + peek(shaping_run.glyphs).advance;
        }
    }
    return position * get_font_units_to_pixel(node.style.font, node.style.font_size);
}
Selection_State :: struct {
    cursor := -1;
    cursor_affinity_upstream := false;
    selection_anchor := -1;
    // This is the x index of the glyph that was at the cursor position when the user started moving
    // the selection up or down.
    align_with := -1;

    dragging_origin: s64;
    dragging_type: Selection_Dragging_Type;
};
// All of the `CARET_*` flags here can be used with or without a selection. The caller may decide
// whether they want to keep or not a selection given the cues here. The only cues that are
// dependent on a selection are SELECT_ALL, EXTEND_SELECTION_TO_START_OF_DOCUMENT,
// EXTEND_SELECTION_TO_END_OF_DOCUMENT, EXTEND_SELECTION_TO_START_OF_LINE,
// EXTEND_SELECTION_TO_END_OF_LINE which can also just be ignored given a circumstance where a
// selection is unwanted.
//
// References:
// - https://support.apple.com/en-us/102650
// - https://support.microsoft.com/en-us/accessibility/windows/keyboard-shortcuts-in-windows
Text_Navigation_Cues :: enum_flags {
    NOTHING :: 0;

    CARET_LEFT_BY_GRAPHEME :: 1;
    CARET_RIGHT_BY_GRAPHEME;
    CARET_UP_LINE;
    CARET_DOWN_LINE;

    CARET_UP_PARAGRAPH;
    CARET_DOWN_PARAGRAPH;

    CARET_UP_PAGE;
    CARET_DOWN_PAGE;

    CARET_LEFT_BY_WORD;
    CARET_RIGHT_BY_WORD;

    CARET_START_OF_LINE;
    CARET_END_OF_LINE;

    CARET_START_OF_DOCUMENT;
    CARET_END_OF_DOCUMENT;

    SELECT_ALL;

    // === These are exclusive to macOS ===
    EXTEND_SELECTION_TO_START_OF_DOCUMENT;
    EXTEND_SELECTION_TO_END_OF_DOCUMENT;
    EXTEND_SELECTION_TO_START_OF_LINE;
    EXTEND_SELECTION_TO_END_OF_LINE;
};
text_navigation_cues :: (
    // This is here so that we can test the other operating systems bindings without having to run
    // the tests on them.
    $bindings_os := OS
) -> Text_Navigation_Cues {
    navigation_cues: Text_Navigation_Cues;

    for event: context.forbear.window.keyboard_state.events {
        if event.kind == .RELEASED  continue;
        pressed := event.kind == .PRESSED;

        shift := (event.modifiers & (.SHIFT_LEFT | .SHIFT_RIGHT)) != 0;
        ctrl := (event.modifiers & (.CONTROL_LEFT | .CONTROL_RIGHT)) != 0;
        alt := (event.modifiers & (.ALT_LEFT | .ALT_RIGHT)) != 0;
        super := (event.modifiers & (.SUPER_LEFT | .SUPER_RIGHT)) != 0;

        up := event.key == .ARROW_UP;
        down := event.key == .ARROW_DOWN;
        left := event.key == .ARROW_LEFT;
        right := event.key == .ARROW_RIGHT;
        home := pressed && event.key == .HOME;
        end := pressed && event.key == .END;
        page_up := event.key == .PAGE_UP;
        page_down := event.key == .PAGE_DOWN;
        a := pressed && event.key == .A;

        #if bindings_os == .MACOS {
            if left  && !super && !alt  navigation_cues |= .CARET_LEFT_BY_GRAPHEME;
            if right && !super && !alt  navigation_cues |= .CARET_RIGHT_BY_GRAPHEME;
            if up    && !super && !alt  navigation_cues |= .CARET_UP_LINE;
            if down  && !super && !alt  navigation_cues |= .CARET_DOWN_LINE;

            if up   && !super && alt  navigation_cues |= .CARET_UP_PARAGRAPH;
            if down && !super && alt  navigation_cues |= .CARET_DOWN_PARAGRAPH;

            // On macOS, Home, End, Page Up and Page Down alone only scroll, they don't move the
            // caret.
            if page_up   && (alt || shift)  navigation_cues |= .CARET_UP_PAGE;
            if page_down && (alt || shift)  navigation_cues |= .CARET_DOWN_PAGE;

            if left  && !super && alt  navigation_cues |= .CARET_LEFT_BY_WORD;
            if right && !super && alt  navigation_cues |= .CARET_RIGHT_BY_WORD;

            if left  && super && !shift  navigation_cues |= .CARET_START_OF_LINE;
            if right && super && !shift  navigation_cues |= .CARET_END_OF_LINE;

            if up   && super && !shift  navigation_cues |= .CARET_START_OF_DOCUMENT;
            if down && super && !shift  navigation_cues |= .CARET_END_OF_DOCUMENT;

            if super && a  navigation_cues |= .SELECT_ALL;

            if shift && ((super && up) || home)   navigation_cues |= .EXTEND_SELECTION_TO_START_OF_DOCUMENT;
            if shift && ((super && down) || end)  navigation_cues |= .EXTEND_SELECTION_TO_END_OF_DOCUMENT;
            if shift && super && left   navigation_cues |= .EXTEND_SELECTION_TO_START_OF_LINE;
            if shift && super && right  navigation_cues |= .EXTEND_SELECTION_TO_END_OF_LINE;
        } else {
            if left  && !ctrl  navigation_cues |= .CARET_LEFT_BY_GRAPHEME;
            if right && !ctrl  navigation_cues |= .CARET_RIGHT_BY_GRAPHEME;
            if up    && !ctrl  navigation_cues |= .CARET_UP_LINE;
            if down  && !ctrl  navigation_cues |= .CARET_DOWN_LINE;

            if up   && ctrl  navigation_cues |= .CARET_UP_PARAGRAPH;
            if down && ctrl  navigation_cues |= .CARET_DOWN_PARAGRAPH;

            if page_up    navigation_cues |= .CARET_UP_PAGE;
            if page_down  navigation_cues |= .CARET_DOWN_PAGE;

            if left  && ctrl  navigation_cues |= .CARET_LEFT_BY_WORD;
            if right && ctrl  navigation_cues |= .CARET_RIGHT_BY_WORD;

            if home && !ctrl  navigation_cues |= .CARET_START_OF_LINE;
            if end  && !ctrl  navigation_cues |= .CARET_END_OF_LINE;

            if home && ctrl  navigation_cues |= .CARET_START_OF_DOCUMENT;
            if end  && ctrl  navigation_cues |= .CARET_END_OF_DOCUMENT;

            if ctrl && a  navigation_cues |= .SELECT_ALL;
        }
    }

    return navigation_cues;
}
// TO-DO: Make use_selection support selecting multiple text nodes instead of just one
use_selection :: (
    using selection_state: *Selection_State,
    text_node: s64,
    // This is here so that we can test the other operating systems bindings without having to run
    // the tests on them.
    $bindings_os := OS
) -> changed: bool {
    changed := false;

    previous_text_node := get_previous_node(text_node);
    if previous_text_node != null {
        shaping_run := previous_text_node.shaping_run;
        positions := previous_text_node.glyph_positions;
        text := shaping_run.text;

        shift := is_key_held(.SHIFT_LEFT) || is_key_held(.SHIFT_RIGHT);

        // TO-DO: We should share this code with the Input component so that it also supports
        // multiline text.
        if shift && selection_anchor != -1 {
            //
            // === keyboard handling ===
            //
            cues := text_navigation_cues(bindings_os);
            // TO-DO(next): Complete the cursor affinity logic.

            if cues & .CARET_LEFT_BY_GRAPHEME {
                glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);
                grapheme_index := previous_grapheme(previous_text_node, glyph_index);
                cursor = cursor_from(previous_text_node, grapheme_index);
                align_with = -1;
                changed = true;
            }
            if cues & .CARET_RIGHT_BY_GRAPHEME {
                glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);
                grapheme_index := next_grapheme(previous_text_node, glyph_index);
                // if is_line_last_glyph(previous_text_node, grapheme_index) {
                //     cursor_affinity_upstream ==
                // }
                cursor = cursor_from(previous_text_node, grapheme_index);
                align_with = -1;
                changed = true;
            }

            if cues & (.CARET_UP_LINE | .CARET_DOWN_LINE) {
                up := (cues & .CARET_UP_LINE) != 0;
                down := (cues & .CARET_DOWN_LINE) != 0;
                glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);
                if align_with == -1 {
                    align_with = min(glyph_index, positions.count - 1);
                }
                align_with_x := positions[align_with].x;

                step := ifx up then -1 else 1;
                i := ifx up then
                    max(current_line_start(previous_text_node, glyph_index, cursor_affinity_upstream) - 1, 0)
                else
                    min(
                        current_line_end(previous_text_node, glyph_index, cursor_affinity_upstream),
                        shaping_run.glyphs.count - 1
                    );
                line_y := positions[i].y;
                closest_distance := Math.FLOAT32_INFINITY;
                while i >= 0 && i < shaping_run.glyphs.count && positions[i].y == line_y {
                    distance := abs(positions[i].x - align_with_x);
                    // Given that the distance is only going to increase, it's clear that we've
                    // already found the closest glyph to the x.
                    if distance > closest_distance then break;
                    closest_distance = distance;
                    cursor = shaping_run.glyphs[i].text_index;
                    i += step;
                }
                if i == 0 && up {
                    cursor = 0;
                }
                if i == shaping_run.glyphs.count - 1 && down {
                    cursor = text.count;
                }
                changed = true;
            }

            if cues & .CARET_UP_PARAGRAPH {
                // TO-DO
            }
            if cues & .CARET_DOWN_PARAGRAPH {
                // TO-DO
            }

            if cues & .CARET_UP_PAGE {
                // TO-DO
            }
            if cues & .CARET_DOWN_PAGE {
                // TO-DO
            }

            if cues & .CARET_LEFT_BY_WORD {
                cursor = previous_word_boundary(text, shaping_run.glyphs, cursor);
                align_with = -1;
                changed = true;
            }
            if cues & .CARET_RIGHT_BY_WORD {
                cursor = next_word_boundary(text, shaping_run.glyphs, cursor);
                align_with = -1;
                changed = true;
            }

            // TO-DO: On macOS, the EXTEND_SELECTION_* cues should only ever grow the selection.
            // Windows keeps the anchor in place, like we're already doing.
            if cues & (.CARET_START_OF_LINE | .EXTEND_SELECTION_TO_START_OF_LINE) {
                glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);
                edge := current_line_start(previous_text_node, glyph_index, cursor_affinity_upstream);
                cursor = cursor_from(previous_text_node, edge);
                align_with = -1;
                changed = true;
            }
            if cues & (.CARET_END_OF_LINE | .EXTEND_SELECTION_TO_END_OF_LINE) {
                glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);
                edge := current_line_end(previous_text_node, glyph_index, cursor_affinity_upstream);
                cursor = cursor_from(previous_text_node, edge);
                cursor_affinity_upstream = true;
                align_with = -1;
                changed = true;
            }

            if cues & (.CARET_START_OF_DOCUMENT | .EXTEND_SELECTION_TO_START_OF_DOCUMENT) {
                cursor = 0;
                cursor_affinity_upstream = false;
                align_with = -1;
                changed = true;
            }
            if cues & (.CARET_END_OF_DOCUMENT | .EXTEND_SELECTION_TO_END_OF_DOCUMENT) {
                cursor = text.count;
                cursor_affinity_upstream = false;
                align_with = -1;
                changed = true;
            }

            if cues & .SELECT_ALL {
                selection_anchor = 0;
                cursor = text.count;
                align_with = -1;
                changed = true;
            }
        }

        dragging := is_dragging(.LEFT);
        {
            //
            // === mouse handling ===
            //
            cursor_closest_to_mouse := find_grapheme_closest_to(
                previous_text_node,
                get_mouse_position()
            );
            if on_mouse_down() {
                dragging_origin = find_grapheme_closest_to(
                    previous_text_node,
                    get_press_position()
                );
                if get_press_count() == {
                    case 3; dragging_type = .LINE;
                    case 2; dragging_type = .WORD;
                    case; dragging_type = .GRAPHEME;
                }
            }
            clicked := on_click(movement_threshold = true);
            if dragging || clicked {
                align_with = -1;
            }
            dragging_target := ifx dragging then cursor_closest_to_mouse else dragging_origin;
            if     (dragging || (clicked && dragging_type != .GRAPHEME))
                && dragging_origin != -1
                && dragging_target != -1 {
                origin_start := dragging_origin;
                origin_end := dragging_origin;
                start := dragging_target;
                end := dragging_target;
                if dragging_type == {
                    case .WORD;
                        origin_start, origin_end = word_surrounding(
                            text,
                            shaping_run.glyphs,
                            dragging_origin
                        );
                        start, end = word_surrounding(
                            text,
                            shaping_run.glyphs,
                            dragging_target
                        );
                    case .LINE;
                        origin_start, origin_end = line_surrounding(
                            previous_text_node,
                            dragging_origin,
                            cursor_affinity_upstream
                        );
                        start, end = line_surrounding(
                            previous_text_node,
                            dragging_target,
                            cursor_affinity_upstream
                        );
                }
                backward := start < origin_start
                         || (   start == origin_start
                             && dragging_origin - origin_start <= origin_end - dragging_origin);
                if backward {
                    selection_anchor = origin_end;
                    cursor = start;
                } else {
                    selection_anchor = origin_start;
                    cursor = end;
                }
                changed = true;
            } else if clicked && dragging_type == .GRAPHEME {
                if !shift {
                    selection_anchor = -1;
                } else if selection_anchor == -1 {
                    selection_anchor = cursor;
                }
                if cursor_closest_to_mouse != -1 {
                    cursor = cursor_closest_to_mouse;
                    changed = true;
                }
            }
        }
        if cursor < 0 || cursor > text.count {
            cursor = clamp(cursor, 0, text.count);
        }
        if selection_anchor > text.count {
            selection_anchor = text.count;
        }
        if selection_anchor == cursor && !dragging {
            // TO-DO: figure out how we can keep this selection if the user is "dragging" with the keyboard
            selection_anchor = -1;
        }
    }
    return changed;
}
Selection :: (
    style: Style,
    using selection_state: *Selection_State,
    text_node: s64,
) {
    previous_node := get_previous_node();
    previous_text_node := get_previous_node(text_node);
    if previous_node != null && previous_text_node != null && selection_anchor != -1 {
        shaping_run := previous_text_node.shaping_run;
        glyph_positions := previous_text_node.glyph_positions;
        selection_anchor_glyph_index := find_glyph_index_at_byte(
            shaping_run.glyphs,
            selection_anchor
        );
        cursor_glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);

        start := min(selection_anchor_glyph_index, cursor_glyph_index);
        end := max(selection_anchor_glyph_index, cursor_glyph_index);

        font_size := previous_text_node.style.font_size;
        font_units_to_pixel := get_font_units_to_pixel(previous_text_node.style.font, font_size);

        Selection_Rectangle :: struct {
            position: Vector2;
            width: float;
        };
        selection_rectangles: [..]Selection_Rectangle;
        if shaping_run.glyphs.count > 0 && start < end {
            line_start := start;
            line := cast(s64) Math.floor(glyph_positions[start].y / shaping_run.line_height + 0.5);
            for start..end {
                it_line := -1;
                if it != end {
                    it_line = cast(s64) Math.floor(  glyph_positions[it].y / shaping_run.line_height
                                                   + 0.5);;
                }
                if it_line != line {
                    last := it - 1;
                    x0 := glyph_positions[line_start].x;
                    x1 := glyph_positions[last].x
                        + max(
                            shaping_run.glyphs[last].advance.x,
                            previous_text_node.style.font.raster_face.units_per_EM / 4.0
                        );
                    array_add(*selection_rectangles, Selection_Rectangle.{
                        position = Vector2.{ x0, line * shaping_run.line_height } * font_units_to_pixel
                                 + previous_text_node.position
                                 - previous_node.position,
                        width = (x1 - x0) * font_units_to_pixel,
                    });
                    line_start = it;
                    line = it_line;
                }
            }
        }

        line_height := shaping_run.line_height * font_units_to_pixel;
        for rect: selection_rectangles {
            element(overwrite(Style.{
                // TO-DO: we should query the selection color of the operating system here
                background = color(hex("#3399FF")),
                placement = relative(rect.position),
                width = fixed(rect.width),
                height = fixed(line_height),
            }, style), key = sprint("%", it_index));
        }
    }
}
Input_Edit_Kind :: enum { OTHER; TYPING; BACKSPACE; DELETE; };
Input_Edit :: struct {
    // This is always the start of where the change is done
    where: s64;
    cursor_before: s64;
    // There's never a selection after an edit
    selection_anchor_before: s64 = -1;
    deleted_length: s64;
    inserted_length: s64;
    deleted_index: s64 = -1;
    inserted_index: s64 = -1;
}
Selection_Dragging_Type :: enum {
    GRAPHEME;
    WORD;
    LINE;
};
Input_State :: struct {
    value: [..]u8;
    last_edit_kind: Input_Edit_Kind;
    // Firstly used for deleted text, secondly for inserted text on the `undo_history`.
    // Never freed in any way.
    history_storage: [..]u8;
    edit_history: [..]Input_Edit;
    undo_history: [..]Input_Edit;
    scheduled_scroll_to_cursor: bool;

    using selection: Selection_State;
}
use_input_state :: (
    initial_value := "",
    initial_cursor := 0,
    initial_selection_anchor := -1,
) -> *Input_State {
    input_state, first_frame := state(Input_State.{
        cursor = initial_cursor,
        selection_anchor = initial_selection_anchor,
    });
    node_pool_allocator := node_pool();

    using input_state;
    value.allocator = node_pool_allocator;
    if first_frame && initial_value.count > 0 {
        initial_bytes: []u8 = ---;
        initial_bytes.data = initial_value.data;
        initial_bytes.count = initial_value.count;
        array_add(*value, ..initial_bytes);
    }
    history_storage.allocator = node_pool_allocator;
    edit_history.allocator = node_pool_allocator;
    undo_history.allocator = node_pool_allocator;
    return input_state;
}
array_insert_at :: (array: *[..]$T, insertion_index: s64, to_insert: []T) {
    assert(insertion_index >= 0);
    assert(insertion_index <= array.count);

    new_count := array.count + to_insert.count;
    if new_count > array.allocated {
        reserve := max(8, 2 * new_count);
        array_reserve(cast(*Resizable_Array) array, reserve, size_of(T));
    }
    array.count = new_count;

    i := array.count - 1;
    while i >= insertion_index + to_insert.count {
        (array.data + i).* = (array.data + i - to_insert.count).*;
        i -= 1;
    }

    for to_insert {
        (array.data + insertion_index + it_index).* = it;
    }
}
array_ordered_remove_interval :: (array: *[]$T, start: s64, count: s64) {
    assert(count > 0);
    assert(count <= array.count);
    assert(start < array.count);

    for i: start..array.count - count - 1 {
        array.*[i] = array.*[i + count];
    }
    array.count -= count;
}
delete_from_input :: (
    using input_state: *Input_State,
    a: s64,
    b: s64,
    edit_kind := Input_Edit_Kind.OTHER
) {
    start := min(a, b);
    end := max(a, b);
    if end > start {
        count := end - start;
        if     edit_kind != .OTHER
        && edit_kind == last_edit_kind
        && peek(edit_history).where == ifx edit_kind == .BACKSPACE then end else start {
            top := peek_pointer(edit_history);
            assert(top.deleted_index + top.deleted_length == history_storage.count);
            storage_at := ifx edit_kind == .BACKSPACE then top.deleted_index else history_storage.count;
            array_insert_at(*history_storage, storage_at, array_view(value, start, count));
            top.where = start;
            top.deleted_length += count;
        } else {
            array_add(*edit_history, .{
                where = start,
                cursor_before = cursor,
                selection_anchor_before = selection_anchor,
                deleted_length = count,
                deleted_index = history_storage.count,
            });
            array_add(*history_storage, ..array_view(value, start, count));
            last_edit_kind = edit_kind;
        }
        array_ordered_remove_interval(*value, start, count);
        array_reset_keeping_memory(*undo_history);
        cursor = start;
        scheduled_scroll_to_cursor = true;
    }
    selection_anchor = -1;
}
insert_into_input :: (
    using input_state: *Input_State,
    input: string,
    a: s64,
    b: s64,
    input_character_filter: Input_Character_Filter = null,
    edit_kind := Input_Edit_Kind.OTHER
) {
    start := min(a, b);
    end := max(a, b);
    edit := Input_Edit.{
        where = start,
        cursor_before = cursor,
        selection_anchor_before = selection_anchor,
        deleted_length = end - start,
    };
    for input {
        if input_character_filter == null || input_character_filter(it) {
            // This makes sure that we only remove the selection if there's at least one character
            // to insert
            if edit.inserted_length == 0 && edit.deleted_length > 0 {
                edit.deleted_index = history_storage.count;
                array_add(*history_storage, ..array_view(value, start, edit.deleted_length));
                array_ordered_remove_interval(*value, start, edit.deleted_length);
            }
            array_insert_at(*value, it, start + edit.inserted_length);
            edit.inserted_length += 1;
        }
    }
    if edit.inserted_length > 0 {
        if     edit_kind != .OTHER
            && edit_kind == last_edit_kind
            && start == end
            && start == peek(edit_history).where + peek(edit_history).inserted_length {
            peek_pointer(edit_history).inserted_length += edit.inserted_length;
        } else {
            array_add(*edit_history, edit);
            last_edit_kind = edit_kind;
        }
        array_reset_keeping_memory(*undo_history);
        cursor = start + edit.inserted_length;
        scheduled_scroll_to_cursor = true;
        selection_anchor = -1;
    }
}
#if C_ABI {
    Input_Character_Filter :: #type (input: u8) -> bool #c_call;
} else {
    Input_Character_Filter :: #type (input: u8) -> bool;
}
// TO-DO: Multiline inputs.
// TO-DO: Support masked inputs (such as a password input).
// TO-DO: How can we report the contents inside of this input to screen readers?
// TO-DO: Once we implement the text selection hook for users, and the multiline Input component,
// we should start figuring out what parts of which of those can become generic pieces of
// code that can be shared between them and with users.
// TO-DO: The API for Input_Character_Filter is not very ergonomic and filtering by bytes doesn't
// fit all use cases.
Input :: (
    style: Style,
    using input_state: *Input_State,
    body: Code = "",
    input_character_filter: Input_Character_Filter = null
) #expand {
    // TO-DO(bug): When typing fast enough, if watching in slow motion, the glyph shows up before
    // the caret moves, because it's relying on the last frame's glyphs and such to position it.
    // TO-DO(bug): When pressing the arrow to the right at the end of an input that has already been
    // scrolled, the text jitters when it should not move at all.
    viewport := get_viewport_size();
    scrolling_state := state(Scrolling_State);
    element(overwrite(Style.{
        background = color(hex("#FFFFFF")),
        border_color = hex("#767676"),
        border_width = all(1),
        border_radius = 2,
        padding = all(5),
        cursor = .TEXT,
        direction = .VERTICAL,
        overflow = .HIDDEN,
        width = fixed(250),
        text_wrapping = .NONE,
        children_offset = -scrolling_state.effective_offset,
    }, style), #code {
        text_node_index := text(
            Style.{ z_index = 1 },
            to_string(value.data, value.count)
        );
        previous_input_node := get_previous_node();
        previous_text_node := get_previous_node(text_node_index);

        scope(Selection(Style.{}, *selection, text_node_index));
        last_cursor := state(-1);
        last_count := state(-1);
        blink_start := state(float64, 0.0);

        if previous_input_node != null && previous_text_node != null && is_window_focused() {
            shaping_run := previous_text_node.shaping_run;
            font_size := previous_text_node.style.font_size;
            font_units_to_pixel := get_font_units_to_pixel(
                previous_text_node.style.font,
                font_size
            );

            line_height := shaping_run.line_height * font_units_to_pixel;

            caret_position := find_cursor_position(previous_text_node, cursor, cursor_affinity_upstream);
            input_inner_height := previous_input_node.size.y
                                - previous_input_node.style.padding.y.x
                                - previous_input_node.style.padding.y.y
                                - previous_input_node.style.border_width.y.x
                                - previous_input_node.style.border_width.y.y;
            caret_position -= scrolling_state.effective_offset;
            caret_position.x += previous_input_node.style.padding.x.x
                              + previous_input_node.style.border_width.x.x;
            caret_position.y += previous_input_node.style.padding.y.x
                              + previous_input_node.style.border_width.y.x
                              + (input_inner_height - previous_text_node.size.y) / 2;

            if cursor != last_cursor.* || value.count != last_count.* {
                blink_start.* = seconds_since_init();
                last_cursor.* = cursor;
                last_count.* = value.count;
            }
            // TO-DO: ideally, we should match what the user of the operating system is used to. Gtk
            // does this in every 1.4s, Windows does this every 530ms, and macOS does this every
            // 560ms.
            visible := Math.fmod_cycling(seconds_since_init() - blink_start.*, 1.06) < 0.53;

            element(Style.{
                placement = relative(caret_position),
                background = color(previous_text_node.style.color
                    * Vector4.{1, 1, 1, ifx visible then 1.0 else 0.0}),
                width = fixed(1),
                height = fixed(line_height),
            });
        }
        scope(use_scrolling(scrolling_state));

        shaping_run: Shaping_Run;
        glyph_positions: []Vector2;
        if previous_text_node != null {
            shaping_run = previous_text_node.shaping_run;
            glyph_positions = previous_text_node.glyph_positions;
        }
        if     scheduled_scroll_to_cursor
            && shaping_run.glyphs.count > 0
            && previous_text_node != null
            && previous_input_node != null {
            cursor_position := find_cursor_position(previous_text_node, cursor, cursor_affinity_upstream);
            input_inner_size := Vector2.{
                inner_size(previous_input_node.*, .HORIZONTAL),
                inner_size(previous_input_node.*, .VERTICAL),
            };
            offset := scrolling_state.offset;
            offset = Vector2.{
                clamp(offset.x, cursor_position.x - input_inner_size.x, cursor_position.x),
                clamp(offset.y, cursor_position.y - input_inner_size.y, cursor_position.y),
            };
            scrolling_state.offset = offset;
            scrolling_state.effective_offset = offset;
            scheduled_scroll_to_cursor = false;
        }

        shift := is_key_held(.SHIFT_LEFT) || is_key_held(.SHIFT_RIGHT);
        ctrl := is_key_held(.CONTROL_LEFT) || is_key_held(.CONTROL_RIGHT);
        alt := is_key_held(.ALT_LEFT) || is_key_held(.ALT_RIGHT);
        super := is_key_held(.SUPER_LEFT) || is_key_held(.SUPER_RIGHT);
        command := #ifx OS == .MACOS then super else ctrl;
        by_word := #ifx OS == .MACOS then alt else ctrl;
        // TO-DO: Ctrl+Home/Cmd+Up/Ctrl+End/Cmd+Down
        by_line := (#ifx OS == .MACOS then super else false) || on_key_down(.HOME) || on_key_down(.END);

        {
            //
            // === deletion and keyboard caret movement ===
            //
            left := on_key_down(.ARROW_LEFT, true) || on_key_down(.HOME);
            right := on_key_down(.ARROW_RIGHT, true) || on_key_down(.END);
            // TO-DO(multiline): arrow up and arrow down should navigate lines. They need to
            // remember the x they started from in the `Selection_State`, so that the caret keeps
            // its column when it goes through shorter lines.

            if (left || right) && !shift && selection_anchor != -1 {
                cursor = ifx left then min(cursor, selection_anchor) else max(cursor, selection_anchor);
            }

            previous, next: s64;
            if shaping_run.glyphs.count > 0 {
                // TO-DO: we're doing find_glyph_index_at_byte quite a lot. Perhaps we should store it
                // in a variable and pass it down?
                glyph_index := find_glyph_index_at_byte(shaping_run.glyphs, cursor);

                previous = max(glyph_index - 1, 0);
                while  previous > 0
                    && !starts_grapheme(shaping_run.glyphs[previous]) { previous -= 1; }
                previous = shaping_run.glyphs[previous].text_index;

                next = min(glyph_index + 1, shaping_run.glyphs.count);
                while  next < shaping_run.glyphs.count
                    && !starts_grapheme(shaping_run.glyphs[next]) { next += 1; }
                next = ifx next < shaping_run.glyphs.count then
                    shaping_run.glyphs[next].text_index
                else
                    value.count;
            }
            if by_word {
                value_string := to_string(value.data, value.count);
                previous = previous_word_boundary(value_string, shaping_run.glyphs, cursor);
                next = next_word_boundary(value_string, shaping_run.glyphs, cursor);
            }
            if by_line {
                previous, next = line_surrounding(previous_text_node, cursor, cursor_affinity_upstream);
            }

            if left || right {
                if shift && selection_anchor == -1 then selection_anchor = cursor;
                if shift || by_word || by_line || selection_anchor == -1 then {
                    cursor = ifx left then previous else next;
                    scheduled_scroll_to_cursor = true;
                }
                if !shift then selection_anchor = -1;
            }

            if command && on_key_down(.A) {
                selection_anchor = 0;
                cursor = value.count;
                scheduled_scroll_to_cursor = true;
            }

            backspace := on_key_down(.BACKSPACE, on_repeat = true);
            forward := on_key_down(.DELETE, on_repeat = true);
            #if OS == .WINDOWS {
                backspace = backspace && !alt;
                forward = forward && !shift;
            }
            if backspace || forward {
                if selection_anchor != -1 {
                    delete_from_input(input_state, cursor, selection_anchor);
                } else if backspace {
                    delete_from_input(input_state, previous, cursor, .BACKSPACE);
                } else {
                    delete_from_input(input_state, cursor, next, .DELETE);
                }
            }
        }

        {
            //
            // === mouse events handling ===
            //

            value_string := to_string(value.data, value.count);
            cursor_closest_to_mouse := find_grapheme_closest_to(
                previous_text_node,
                get_mouse_position()
            );
            if on_mouse_down() {
                dragging_origin = find_grapheme_closest_to(
                    previous_text_node,
                    get_press_position()
                );
                if get_press_count() == {
                    case 3; dragging_type = .LINE;
                    case 2; dragging_type = .WORD;
                    case; dragging_type = .GRAPHEME;
                }
            }
            dragging := is_dragging(.LEFT);
            clicked := on_click(movement_threshold = true);
            dragging_target := ifx dragging then cursor_closest_to_mouse else dragging_origin;
            if     (dragging || (clicked && dragging_type != .GRAPHEME))
                && dragging_origin != -1
                && dragging_target != -1 {
                origin_start := dragging_origin;
                origin_end := dragging_origin;
                start := dragging_target;
                end := dragging_target;
                if dragging_type == {
                    case .WORD;
                        origin_start, origin_end = word_surrounding(
                            value_string,
                            shaping_run.glyphs,
                            dragging_origin,
                        );
                        start, end = word_surrounding(
                            value_string,
                            shaping_run.glyphs,
                            dragging_target,
                        );
                    case .LINE;
                        origin_start, origin_end = line_surrounding(
                            previous_text_node,
                            dragging_origin,
                            cursor_affinity_upstream
                        );
                        start, end = line_surrounding(previous_text_node, dragging_target, cursor_affinity_upstream);
                }
                backward := start < origin_start
                         || (   start == origin_start
                             && dragging_origin - origin_start <= origin_end - dragging_origin);
                if backward {
                    selection_anchor = origin_end;
                    cursor = start;
                } else {
                    selection_anchor = origin_start;
                    cursor = end;
                }
                scheduled_scroll_to_cursor = true;
            } else if clicked && dragging_type == .GRAPHEME {
                if !shift {
                    selection_anchor = -1;
                } else if selection_anchor == -1 {
                    selection_anchor = cursor;
                }
                if cursor_closest_to_mouse != -1 {
                    cursor = cursor_closest_to_mouse;
                    scheduled_scroll_to_cursor = true;
                }
            }
            if cursor < 0 || cursor > value.count {
                cursor = clamp(cursor, 0, value.count);
            }
            if selection_anchor > value.count {
                selection_anchor = value.count;
            }
            if selection_anchor == cursor && !dragging {
                selection_anchor = -1;
            }
        }

        insert_at := ifx selection_anchor == -1 then
            cursor
        else
            selection_anchor;
        // TO-DO(multiline): Handle `Enter` by inserting a new line.
        // TO-DO(multiline): Nothing filters line breaks out of what is typed or pasted, so a single
        // line Input needs to strip them. Pasted text from Windows also brings "\r\n".
        // TO-DO: IME support
        insert_into_input(
            input_state,
            get_text_input(),
            cursor,
            insert_at,
            input_character_filter,
            .TYPING
        );

        {
            //
            // === clipboard handling ===
            //

            paste := command && on_key_down(.V, on_repeat = true);
            copy := command && on_key_down(.C);
            cut := command && on_key_down(.X);
            #if OS == .WINDOWS {
                paste = paste || (shift && on_key_down(.INSERT, on_repeat = true));
                copy = copy || (command && on_key_down(.INSERT));
                cut = cut || (shift && on_key_down(.DELETE));
            }
            if paste {
                insert_into_input(
                    input_state,
                    get_clipboard_text(),
                    cursor,
                    insert_at,
                    input_character_filter,
                );
            }
            if copy && selection_anchor != -1 && value.count > 0 {
                start := min(cursor, selection_anchor);
                end := max(cursor, selection_anchor);
                copy_to_clipboard(to_string(value.data + start, end - start));
            }
            if cut && selection_anchor != -1 && value.count > 0 {
                start := min(cursor, selection_anchor);
                end := max(cursor, selection_anchor);
                copy_to_clipboard(to_string(value.data + start, end - start));
                delete_from_input(input_state, cursor, selection_anchor);
                selection_anchor = -1;
            }
        }

        {
            //
            // === undo/redo handling ===
            //

            undo := command && !shift && on_key_down(.Z, on_repeat = true);
            #if OS == .WINDOWS {
                undo = undo || (alt && !shift && on_key_down(.BACKSPACE, on_repeat = true));
            }
            if undo && edit_history.count > 0 {
                edit := pop(*edit_history);
                if edit.inserted_length > 0 {
                    if edit.inserted_index == -1 {
                        edit.inserted_index = history_storage.count;
                        array_add(
                            *history_storage,
                            ..array_view(value, edit.where, edit.inserted_length)
                        );
                    }
                    array_ordered_remove_interval(*value, edit.where, edit.inserted_length);
                }
                if edit.deleted_length > 0 {
                    array_insert_at(
                        *value,
                        edit.where,
                        array_view(history_storage, edit.deleted_index, edit.deleted_length)
                    );
                }
                cursor = edit.cursor_before;
                scheduled_scroll_to_cursor = true;
                selection_anchor = edit.selection_anchor_before;
                array_add(*undo_history, edit);
                last_edit_kind = .OTHER;
            }
            redo := command && shift && on_key_down(.Z, on_repeat = true);
            #if OS == .WINDOWS {
                redo = redo
                    || (command && on_key_down(.Y, on_repeat = true))
                    || (alt && shift && on_key_down(.BACKSPACE, on_repeat = true));
            }
            if redo && undo_history.count > 0 {
                edit := pop(*undo_history);
                if edit.deleted_length > 0 {
                    array_ordered_remove_interval(*value, edit.where, edit.deleted_length);
                }
                if edit.inserted_length > 0 {
                    array_insert_at(
                        *value,
                        edit.where,
                        array_view(history_storage, edit.inserted_index, edit.inserted_length)
                    );
                }
                cursor = edit.where + edit.inserted_length;
                scheduled_scroll_to_cursor = true;
                selection_anchor = -1;
                array_add(*edit_history, edit);
                last_edit_kind = .OTHER;
            }
        }

        // This ensures that the glyphs from the previous frame are always up to date, since the text is
        // expected to have been rendered before use_input is called.
        set_node_glyphs(
            get_node(text_node_index),
            to_string(value.data, value.count)
        );

        #insert body;
    });
}

// TO-DO: Assess if this value should be 1) dynamic, 2) configurable by the user and 3) determined
// by the opearting system.
SCROLL_MULTIPLIER :: 48;
Mouse_State :: struct {
    #if OS == .LINUX {
        serial: u32;
    }
    inside: bool;
    position: Vector2;
    scroll_delta: Vector2;
    precise_scrolling: bool;

    cursor: Cursor;

    press_position: [MOUSE_BUTTON_COUNT]Vector2;
    press_time: [MOUSE_BUTTON_COUNT]float64;
    // Counts press mouse_press counts in the interval dependent on the operating system. Generally,
    // around 500ms.
    consecutive_press_count: [MOUSE_BUTTON_COUNT]u32;
    pressed: [MOUSE_BUTTON_COUNT]bool;
    released: [MOUSE_BUTTON_COUNT]bool;
    held: [MOUSE_BUTTON_COUNT]bool;
};
mouse_press :: (using state: *Mouse_State, button: Mouse_Button, new_position: Vector2) {
    now := seconds_since_init();
    delta := new_position - press_position[button];
    interval: float64;
    #if OS == .WINDOWS {
        interval = (cast(float64)GetDoubleClickTime()) / 1000.0;
    } else #if OS == .MACOS {
        double_click_interval: (*void, *void) -> float64 #c_call = xx objc_msgSend;
        interval = double_click_interval(classes.NSEvent, selectors.doubleClickInterval);
    } else {
        // See https://docs.gtk.org/gtk4/property.Settings.gtk-double-click-time.html and
        // https://doc.qt.io/qt-6/qapplication.html.
        interval = 0.4;
    }
    if now - press_time[button] < interval && delta.x*delta.x + delta.y*delta.y <= 4*4 {
        consecutive_press_count[button] += 1;
    } else {
        consecutive_press_count[button] = 1;
    }
    press_time[button] = now;
    position = new_position;
    press_position[button] = new_position;
    pressed[button] = true;
    held[button] = true;
}
mouse_release :: (using state: *Mouse_State, button: Mouse_Button) {
    released[button] = true;
    held[button] = false;
}
Keyboard_State :: struct {
    #if OS == .WINDOWS {
        // Used in WM_CHAR since Windows inputs utf16 piece by piece and
        // we want to convert to utf8
        high_surrogate: u16;
    } else #if OS == .LINUX {
        serial: u32;
        inside: bool;

        // The Wayland protocol does not handle keys repeating and their rates, they
        // just inform you how they should be repeated.
        //
        // There is no alternative to this in Linux, so we have to handle it ourselves.
        repeating_key: Key;
        repeating_key_code: u32;
        next_repeat: float64;
        // in characters per second
        repeat_rate: s32;
        // in milliseconds
        repeat_delay: s32;
    }
    events_buffer: [32 * 3]Key_Event;
    events: []Key_Event;
    held: [776]Key;
    simulated: bool;
};
#scope_file
init_keyboard_state :: (using state: *Keyboard_State) {
    events.data = events_buffer.data;
    events.count = 0;
}
add_key_event :: (events: *[]Key_Event, kind: Key_Event.Kind, key: Key) {
    assert(events.count < 32 * 3);
    events.count += 1;
    events.*[events.count - 1] = .{ modifiers = current_modifiers(), kind = kind, key = key };
}
current_modifiers :: () -> Modifiers {
    modifiers: Modifiers;
    #if OS == .WINDOWS {
        if GetKeyState(VK_LSHIFT) < 0 modifiers |= .SHIFT_LEFT;
        if GetKeyState(VK_RSHIFT) < 0 modifiers |= .SHIFT_RIGHT;
        if GetKeyState(VK_LCONTROL) < 0 modifiers |= .CONTROL_LEFT;
        if GetKeyState(VK_RCONTROL) < 0 modifiers |= .CONTROL_RIGHT;
        if GetKeyState(VK_LMENU) < 0 modifiers |= .ALT_LEFT;
        if GetKeyState(VK_RMENU) < 0 modifiers |= .ALT_RIGHT;
        if GetKeyState(VK_LWIN) < 0 modifiers |= .SUPER_LEFT;
        if GetKeyState(VK_RWIN) < 0 modifiers |= .SUPER_RIGHT;
    } else #if OS == .MACOS {
        flags := get_u64(classes.NSEvent, selectors.modifierFlags);
        if flags & 0x00000001 modifiers |= .CONTROL_LEFT;
        if flags & 0x00002000 modifiers |= .CONTROL_RIGHT;
        if flags & 0x00000002 modifiers |= .SHIFT_LEFT;
        if flags & 0x00000004 modifiers |= .SHIFT_RIGHT;
        if flags & 0x00000020 modifiers |= .ALT_LEFT;
        if flags & 0x00000040 modifiers |= .ALT_RIGHT;
        if flags & 0x00000008 modifiers |= .SUPER_LEFT;
        if flags & 0x00000010 modifiers |= .SUPER_RIGHT;
    } else #if OS == .LINUX {
        using context.forbear.window.keyboard_state;
        key_state := context.forbear.backend.connection.key_state;
        if xkb_state_mod_name_is_active(
            key_state,
            XKB_MOD_NAME_SHIFT.data,
            .XKB_STATE_MODS_EFFECTIVE
        ) == 1 {
            if held[62] != 0 modifiers |= .SHIFT_RIGHT;
            if held[50] != 0 || held[62] == 0 modifiers |= .SHIFT_LEFT;
        }
        if xkb_state_mod_name_is_active(
            key_state,
            XKB_MOD_NAME_CTRL.data,
            .XKB_STATE_MODS_EFFECTIVE
        ) == 1 {
            if held[105] != 0 modifiers |= .CONTROL_RIGHT;
            if held[37] != 0 || held[105] == 0 modifiers |= .CONTROL_LEFT;
        }
        if xkb_state_mod_name_is_active(
            key_state,
            XKB_MOD_NAME_ALT.data,
            .XKB_STATE_MODS_EFFECTIVE
        ) == 1 {
            if held[108] != 0 modifiers |= .ALT_RIGHT;
            if held[64] != 0 || held[108] == 0 modifiers |= .ALT_LEFT;
        }
        if xkb_state_mod_name_is_active(
            key_state,
            XKB_MOD_NAME_LOGO.data,
            .XKB_STATE_MODS_EFFECTIVE
        ) == 1 {
            if held[134] != 0 modifiers |= .SUPER_RIGHT;
            if held[133] != 0 || held[134] == 0 modifiers |= .SUPER_LEFT;
        }
    }
    return modifiers;
}
// This ensures that the keys held are updated as the modifiers change, so that, in a US Keyboard Layout doing SHIFT+EQUALS holds PLUS, and then releasing SHIFT makes it hold EQUALS. This only applies for keys that
update_held_keys_by_modifiers :: (backend: *Backend, using state: *Keyboard_State) {
    for key, code: held {
        // Only update the keys that correspond to Unicode characters
        if key != 0 && key < .ESCAPE {
            #if OS == .WINDOWS {
                vk := MapVirtualKeyW(xx ((code & 0xFF) | (ifx code & 0x100 then 0xE000 else 0)), MAPVK_VSC_TO_VK_EX);
                new_key := key_from_virtual_key(vk, cast(u32) code & 0xFF);
            } else #if OS == .MACOS {
                new_key := key_from_key_code(xx code);
            } else #if OS == .LINUX {
                new_key := key_from_keysym(xkb_state_key_get_one_sym(backend.connection.key_state, xx code));
            }
            if new_key != 0 && key != new_key {
                // This means that this key changes with some modifier on or off, so, we need to replace the previous
                // key it represented in favor of a new one. We also need to trigger the release and pressed key events
                // for both keys.
                add_key_event(*events, .RELEASED, key);
                held[code] = new_key;
                #if OS == .LINUX {
                    if repeating_key_code == code {
                        repeating_key = new_key;
                    }
                }
            }
        }
    }
}
#scope_export
Modifiers :: enum_flags u8 {
    SHIFT_LEFT; SHIFT_RIGHT; CONTROL_LEFT;
    CONTROL_RIGHT; ALT_LEFT; ALT_RIGHT;
    SUPER_LEFT; SUPER_RIGHT;
}
Key_Event :: struct {
    Kind :: enum u8 {
        REPEATED; RELEASED; PRESSED;
    };

    kind: Kind;
    key: Key;
    modifiers: Modifiers;
}
Key :: enum u32 {
    // Printable keys are their Unicode code point: cast(Key) #char "+"
    A :: #char "a"; B :: #char "b"; C :: #char "c"; D :: #char "d"; E :: #char "e"; F :: #char "f";
    G :: #char "g"; H :: #char "h"; I :: #char "i"; J :: #char "j"; K :: #char "k"; L :: #char "l";
    M :: #char "m"; N :: #char "n"; O :: #char "o"; P :: #char "p"; Q :: #char "q"; R :: #char "r";
    S :: #char "s"; T :: #char "t"; U :: #char "u"; V :: #char "v"; W :: #char "w"; X :: #char "x";
    Y :: #char "y"; Z :: #char "z";

    DIGIT_0 :: #char "0"; DIGIT_1 :: #char "1"; DIGIT_2 :: #char "2"; DIGIT_3 :: #char "3"; DIGIT_4 :: #char "4";
    DIGIT_5 :: #char "5"; DIGIT_6 :: #char "6"; DIGIT_7 :: #char "7"; DIGIT_8 :: #char "8"; DIGIT_9 :: #char "9";

    SPACE :: #char " ";
    EXCLAMATION :: #char "!";
    QUOTE :: #char "\"";
    HASH :: #char "#";
    DOLLAR :: #char "$";
    PERCENT :: #char "%";
    AMPERSAND :: #char "&";
    APOSTROPHE :: #char "'";
    PARENTHESIS_LEFT :: #char "(";
    PARENTHESIS_RIGHT :: #char ")";
    ASTERISK :: #char "*";
    PLUS :: #char "+";
    COMMA :: #char ",";
    MINUS :: #char "-";
    PERIOD :: #char ".";
    SLASH :: #char "/";
    COLON :: #char ":";
    SEMICOLON :: #char ";";
    LESS :: #char "<";
    EQUAL :: #char "=";
    GREATER :: #char ">";
    QUESTION :: #char "?";
    AT :: #char "@";
    BRACKET_LEFT :: #char "[";
    BACKSLASH :: #char "\\";
    BRACKET_RIGHT :: #char "]";
    CARET :: #char "^";
    UNDERSCORE :: #char "_";
    GRAVE :: #char "`";
    BRACE_LEFT :: #char "{";
    PIPE :: #char "|";
    BRACE_RIGHT :: #char "}";
    TILDE :: #char "~";

    ESCAPE :: 0x110000;  // First value above the Unicode range
    ENTER;
    TAB;
    BACKSPACE;
    DELETE;
    INSERT;
    ARROW_LEFT; ARROW_RIGHT; ARROW_UP; ARROW_DOWN;
    HOME; END; PAGE_UP; PAGE_DOWN;
    F1; F2; F3; F4; F5; F6; F7; F8; F9; F10; F11; F12;
    F13; F14; F15; F16; F17; F18; F19; F20;
    SHIFT_LEFT; SHIFT_RIGHT; CONTROL_LEFT; CONTROL_RIGHT;
    ALT_LEFT; ALT_RIGHT; SUPER_LEFT; SUPER_RIGHT;
    CAPS_LOCK;
    FUNCTION; // Only available on macOS and Linux
    VOLUME_UP; VOLUME_DOWN; VOLUME_MUTE;
    CONTEXT_MENU;
    HELP;
    OPTION_LEFT :: ALT_LEFT;
    OPTION_RIGHT :: ALT_RIGHT;
    COMMAND_LEFT :: SUPER_LEFT;
    COMMAND_RIGHT :: SUPER_RIGHT;
}
MOUSE_BUTTON_COUNT :: #run enum_highest_value(Mouse_Button) + 1;
Mouse_Button :: enum {
    #if OS == .LINUX {
        LEFT;
        RIGHT;
        MIDDLE;
        SIDE;
        EXTRA;
        FORWARD;
        BACK;
        TASK;
    } else {
        LEFT;
        RIGHT;
        MIDDLE;
        BACK;
        FORWARD;
    }
};
get_delta_time :: () -> float {
    return context.forbear.delta_time;
}
get_last_frame_time :: () -> float64 {
    return context.forbear.last_frame_time;
}
get_viewport_size :: () -> Vector2 {
    using context.forbear;
    return Vector2.{cast(float)window.width, cast(float)window.height} / (cast(float)window.scale);
}
get_mouse_position :: () -> Vector2 {
    return context.forbear.window.mouse_state.position;
}
is_mouse_inside :: () -> bool {
    using context.forbear;
    previous_node := get_previous_node();
    position := get_mouse_position();
    return previous_node != null
        && window.mouse_state.inside
        && is_point_inside(position, previous_node);
}
is_mouse_held :: (button := Mouse_Button.LEFT) -> bool {
    using context.forbear;
    return window.mouse_state.held[button] && window.mouse_state.inside;
}
get_scroll_delta :: () -> Vector2 {
    using context.forbear.window.mouse_state;
    return scroll_delta;
}
is_precise_scrolling :: () -> bool {
    using context.forbear.window.mouse_state;
    return precise_scrolling;
}
on_mouse_down :: (button := Mouse_Button.LEFT, check_inside := true) -> bool {
    return context.forbear.window.mouse_state.pressed[button]
        && (!check_inside || is_mouse_inside());
}
on_mouse_up :: (button := Mouse_Button.LEFT, check_inside := true) -> bool {
    return context.forbear.window.mouse_state.released[button]
        && (!check_inside || is_mouse_inside());
}
is_point_inside :: (point: Vector2, node: *Node) -> bool {
    return point.x >= node.position.x
        && point.y >= node.position.y
        && point.x <= node.position.x + node.size.x
        && point.y <= node.position.y + node.size.y;
}
get_press_position :: (button := Mouse_Button.LEFT) -> Vector2 {
    return context.forbear.window.mouse_state.press_position[button];
}
get_press_count :: (button := Mouse_Button.LEFT) -> u32 {
    return context.forbear.window.mouse_state.consecutive_press_count[button];
}
is_dragging :: (button := Mouse_Button.LEFT) -> bool {
    using context.forbear;
    previous_node := get_previous_node();
    if previous_node != null {
        press_position := window.mouse_state.press_position[button];
        mouse := get_mouse_position();
        delta := mouse - press_position;
        moved := delta.x*delta.x + delta.y*delta.y > 4*4;
        return window.mouse_state.held[button]
            && is_point_inside(press_position, previous_node)
            && moved;
    } else {
        return false;
    }
}
on_triple_click :: (button := Mouse_Button.LEFT, check_inside := true) -> bool {
    return on_click(button, check_inside, movement_threshold = true)
        && get_press_count(button) == 3;
}
on_double_click :: (button := Mouse_Button.LEFT, check_inside := true) -> bool {
    return on_click(button, check_inside, movement_threshold = true)
        && get_press_count(button) == 2;
}
on_click :: (
    button := Mouse_Button.LEFT,
    check_inside := true,
    movement_threshold := false
) -> bool {
    using context.forbear;
    if on_mouse_up(button, check_inside) {
        previous_node := get_previous_node();
        assert(previous_node != null, "the previous node should exist if is_mouse_inside is true");
        mouse := get_mouse_position();
        press_position := window.mouse_state.press_position[button];
        delta := mouse - press_position;
        moved := delta.x*delta.x + delta.y*delta.y > 4*4;
        return is_point_inside(press_position, previous_node) && (!movement_threshold || !moved);
    } else {
        return false;
    }
}
// TO-DO: Currently, this only supports text, but we should support other clipboard content types.
// Each operating system defines the type in the clipboard in a different manner, which make this quite difficult.
get_clipboard_text :: () -> string {
    return context.forbear.backend.clipboard_text;
}
copy_to_clipboard :: (text: string) {
    using context.forbear;
    #if OS == .WINDOWS {
        units := MultiByteToWideChar(CP_UTF8, 0, text.data, xx text.count, null, 0);
        memory := GlobalAlloc(GMEM_MOVEABLE, cast(u64) (units + 1) * size_of(u16));
        wide := cast(*u16) GlobalLock(memory);
        MultiByteToWideChar(CP_UTF8, 0, text.data, xx text.count, wide, units);
        wide[units] = 0;
        GlobalUnlock(memory);

        if OpenClipboard(window.hwnd) {
            EmptyClipboard();
            if !SetClipboardData(CF_UNICODETEXT, memory) {
                GlobalFree(memory);
            }
            CloseClipboard();
        } else {
            GlobalFree(memory);
        }
    } else #if OS == .MACOS {
        pool := objc_send(objc_send(classes.NSAutoreleasePool, selectors.alloc), selectors.init);
        defer objc_send(pool, selectors.drain);

        // TO-DO(depessimization): this also applies in other places where we use Apple's APIs, but we should be looking
        // for ways to minimize the amount of stupid heap allocations Apple forces us to do. This is kind of impossible
        // because of Objective C, though.
        nsstring := init_string(
            objc_send(classes.NSString, selectors.alloc),
            selectors.initWithBytes_length_encoding_,
            text.data,
            xx text.count,
            NSUTF8StringEncoding
        );
        defer objc_send(nsstring, selectors.release);
        clear_contents: (*void, *void) -> s64 #c_call = xx objc_msgSend;
        backend.clipboard_change_count = clear_contents(backend.pasteboard, selectors.clearContents);
        set_string: (*void, *void, *void, *void) -> bool #c_call = xx objc_msgSend;
        set_string(backend.pasteboard, selectors.setString_forType_, nsstring, NSPasteboardTypeString);

        if text.count > backend.clipboard_text_buffer.count {
            backend.clipboard_text_buffer.data = realloc(
                backend.clipboard_text_buffer.data,
                text.count,
                backend.clipboard_text_buffer.count,,
                parent_allocator
            );
            backend.clipboard_text_buffer.count = text.count;
        }
        memcpy(backend.clipboard_text_buffer.data, text.data, text.count);
        backend.clipboard_text.data = backend.clipboard_text_buffer.data;
        backend.clipboard_text.count = text.count;
    } else #if OS == .LINUX {
        connection := *backend.connection;
        if connection.wl_data_device_id != 0 {
            if text.count > backend.clipboard_text_buffer.count {
                backend.clipboard_text_buffer.data = realloc(
                    backend.clipboard_text_buffer.data,
                    text.count,
                    backend.clipboard_text_buffer.count,,
                    parent_allocator
                );
                backend.clipboard_text_buffer.count = text.count;
            }
            for 0..text.count - 1 {
                backend.clipboard_text_buffer.data[it] = text.data[it];
            }
            backend.clipboard_text.data = backend.clipboard_text_buffer.data;
            backend.clipboard_text.count = text.count;

            if backend.clipboard_wl_data_source_id != 0 {
                send_wayland_message(
                    connection,
                    backend.clipboard_wl_data_source_id,
                    Wl_Data_Source_Request_Destroy.{}
                );
            }
            backend.clipboard_wl_data_source_id = new_wayland_client_object(
                connection,
                .WL_DATA_SOURCE
            );
            send_wayland_message(
                connection,
                connection.wl_data_device_manager_id,
                Wl_Data_Device_Manager_Request_Create_Data_Source.{ id = backend.clipboard_wl_data_source_id }
            );
            send_wayland_message(
                connection,
                backend.clipboard_wl_data_source_id,
                Wl_Data_Source_Request_Offer.{ mime_type = "text/plain;charset=utf-8" }
            );
            send_wayland_message(
                connection,
                connection.wl_data_device_id,
                Wl_Data_Device_Request_Set_Selection.{
                    source = backend.clipboard_wl_data_source_id,
                    serial = backend.clipboard_selection_serial
                }
            );
        }
    }
}
Preferred_Theme :: enum u32 { DARK; LIGHT; }
get_preferred_theme :: () -> Preferred_Theme {
    // TO-DO: detect the preferred theme on Linux and macOS, they are always LIGHT for now
    return context.forbear.window.theme;
}
is_window_focused :: () -> bool {
    using context.forbear;
    #if OS == .WINDOWS {
        return GetForegroundWindow() == window.hwnd;
    } else #if OS == .MACOS {
        return objc_send(backend.app, selectors.keyWindow) == window.ns_window;
    } else #if OS == .LINUX {
        return window.keyboard_state.inside;
    }
}
set_cursor :: (cursor: Cursor) {
    using context.forbear;
    if window.mouse_state.cursor != cursor {
        window.mouse_state.cursor = cursor;
        if window.mouse_state.inside {
            #if OS == .WINDOWS {
                SetCursor(window.backend.cursors[cursor]);
            } else #if OS == .MACOS {
                objc_send(backend.cursors[cursor], selectors.set);
            } else #if OS == .LINUX {
                if backend.connection.wp_cursor_shape_device_id != 0 {
                    send_wayland_message(
                        *backend.connection,
                        backend.connection.wp_cursor_shape_device_id,
                        Wp_Cursor_Shape_Device_V1_Request_Set_Shape.{
                            serial = window.mouse_state.serial,
                            shape = CURSOR_SHAPES[cursor],
                        }
                    );
                }
            }
        }
    }
}
get_text_input :: () -> string {
    return context.forbear.window.text;
}
on_paste :: (on_repeat := false) -> bool {
    // TO-DO: on Windows, we should also handle WM_PASTE and return true here
    return on_key_down(.V, on_repeat, modifiers = .CONTROL_LEFT)
        || on_key_down(.INSERT, on_repeat, modifiers = .SHIFT_LEFT);
}
on_key_down :: (code_point: u32, on_repeat := false, modifiers: Modifiers = 0) -> bool {
    return on_key_down(cast(Key) code_point, on_repeat, modifiers);
}
on_key_down :: (key: Key, on_repeat := false, modifiers: Modifiers = 0) -> bool {
    using context.forbear.window.keyboard_state;
    for event: events {
        if     (event.kind == .PRESSED || (on_repeat && event.kind == .REPEATED))
            && event.key == key
            && (event.modifiers & modifiers) == modifiers {
            return true;
        }
    }
    return false;
}
on_key_up :: (code_point: u32, modifiers: Modifiers = 0) -> bool {
    return on_key_up(cast(Key) code_point, modifiers);
}
on_key_up :: (key: Key, modifiers: Modifiers = 0) -> bool {
    using context.forbear.window.keyboard_state;
    for event: events {
        if     event.kind == .RELEASED
            && event.key == key
            && (event.modifiers & modifiers) == modifiers {
            return true;
        }
    }
    return false;
}
is_key_held :: (key: Key) -> bool {
    using context.forbear.window.keyboard_state;
    // TO-DO(depessimization): we should lookup the key by code, not iterate through all held keys?
    for held if it == key {
        return true;
    }
    return false;
}
#scope_file
get_justification :: (node: *Node, direction: Direction) -> Alignment #expand {
    if direction == Direction.HORIZONTAL {
        return node.style.x_justification;
    } else {
        return node.style.y_justification;
    }
}
get_preferred_size :: (node: *Node, direction: Direction) -> Sizing #expand {
    if direction == Direction.HORIZONTAL {
        return node.style.width;
    } else {
        return node.style.height;
    }
}
should_fit_min :: (node: *Node, direction: Direction) -> bool #expand {
    if direction == .HORIZONTAL {
        return isnan(node.style.min_width) && node.style.width.kind != .FIXED;
    } else {
        return isnan(node.style.min_height) && node.style.height.kind != .FIXED;
    }
}
clamp :: (v: *Vector2, a: Vector2, b: Vector2) #expand {
    v.x = clamp(v.x, a.x, b.x);
    v.y = clamp(v.y, a.y, b.y);
}
add :: (vector: *Vector2, direction: Direction, increment: float) #expand {
    if direction == Direction.HORIZONTAL {
        vector.x += increment;
    } else {
        vector.y += increment;
    }
}
get :: (vector: Vector2, direction: Direction) -> float #expand {
    if direction == Direction.HORIZONTAL {
        return vector.x;
    } else {
        return vector.y;
    }
}
set :: (vector: *Vector2, direction: Direction, value: float) #expand {
    if direction == Direction.HORIZONTAL {
        vector.x = value;
    } else {
        vector.y = value;
    }
}
outer_size :: (node: Node, direction: Direction) -> float {
    margin := get(node.style.margin, direction);
    return get(node.size, direction) + margin.x + margin.y;

}
inner_size :: (node: Node, direction: Direction) -> float {
    return get(node.size, direction) - fitting_base(node, direction);
}
fitting_base :: (node: Node, direction: Direction) -> float {
    padding_axis := get(node.style.padding, direction);
    padding := padding_axis.x + padding_axis.y;
    border_axis := get(node.style.border_width, direction);
    border := border_axis.x + border_axis.y;
    return padding + border;
}
#scope_export

Node_Tree :: [..]Node;
append_to_node_tree :: (
    node_tree: *Node_Tree,
    parent_index: s64 = -1
) -> pointer: *Node, index: s64 {
    index := node_tree.count;
    node := Node.{
        parent = parent_index,
        tree = node_tree,
    };
    if parent_index != -1 {
        parent := *node_tree.*[parent_index];
        if parent.last_child != -1 {
            node_tree.*[parent.last_child].next_sibling = index;
        }
        node.previous_sibling = parent.last_child;
        if parent.first_child == -1 {
            parent.first_child = index;
        }
        parent.last_child = index;
    }
    array_add(node_tree, node);
    return *node_tree.*[index], index;
}

Node_Opening_Data :: struct {
    parent_index: s64;
    scope_key: u64;
    base_style: Base_Style;
    node_index: s64;
};
// Since components/hooks/scopes (all the same thing) are actually nodes, this function is used so that element
// creation, get_node and get_previous_node calls are all properly using the closest parent that's an element instead of
// the direct parent which might be a scope.
//
// TO-DO: This is a terrible trade-off for using a single fat struct for both scopes and elements.
get_parent_element_index :: () -> s64 {
    using context.forbear;
    element_ancestor_index := parent_index;
    previous_parent_index := parent_index;
    while  element_ancestor_index != -1
        && node_trees[frame % 2][element_ancestor_index].kind == .SCOPE {
        element_ancestor_index = node_trees[frame % 2][element_ancestor_index].parent;
    }
    return element_ancestor_index;
}
// Overload of open_element that automatically computes the key_hash from a manual key, the scope_key and the
// caller_location.
//
// Internal API, use the `element` macro.
open_element :: (style: Style, key := "", location := #caller_location) -> Node_Opening_Data {
    key_hash: u64;
    if key.count > 0 {
        key_hash = fnv1a_hash(key.data, key.count);
    } else {
        key_hash = fnv1a_hash(*location, size_of(Source_Code_Location));
    }
    if context.forbear.scope_key != U64_MAX {
        key_hash = fnv1a_hash(context.forbear.scope_key, key_hash);
    }
    return open_element(style, key_hash);
}
// Intermediary API that's used from adapters, such as the JavaScript one. When in jai, use `element`.
open_element :: (style: Style, key_hash: u64) -> Node_Opening_Data {
    previous_parent_index := context.forbear.parent_index;
    parent_index := get_parent_element_index();

    node_tree := *context.forbear.node_trees[context.forbear.frame % 2];

    node, index := append_to_node_tree(node_tree, parent_index);
    previous_base_style := context.forbear.base_style;
    complete_with(style, context.forbear.base_style, *node.style);
    context.forbear.base_style = from(node.style);
    if style.z_index < U16_MAX {
        node.z = style.z_index;
    } else if parent_index != -1 {
        node.z = node_tree.*[parent_index].z;
    }
    node.key = key_hash;
    if node.style.width.kind == {
        // We don't handle FIT or GROW since the node already has the right width by default
        case Sizing.Kind.FIXED;
            node.size.x = node.style.width.fixed;
    }
    if node.style.height.kind == {
        // We don't handle FIT or GROW since the node already has the right width by default
        case Sizing.Kind.FIXED;
            node.size.y = node.style.height.fixed;
    }
    if !isnan(node.style.min_width) {
        node.min_size.x = node.style.min_width;
    } else if node.style.width.kind == .FIXED {
        node.min_size.x = node.style.width.fixed;
    }
    if !isnan(node.style.min_height) {
        node.min_size.y = node.style.min_height;
    } else if node.style.height.kind == .FIXED {
        node.min_size.y = node.style.height.fixed;
    }
    if !isnan(node.style.max_width) {
        node.max_size.x = node.style.max_width;
    } else if node.style.width.kind == .FIXED {
        node.max_size.x = node.style.width.fixed;
    }
    if !isnan(node.style.max_height) {
        node.max_size.y = node.style.max_height;
    } else if node.style.height.kind == .FIXED {
        node.max_size.y = node.style.height.fixed;
    }

    node.size.x = clamp(node.size.x, node.min_size.x, node.max_size.x);
    node.size.y = clamp(node.size.y, node.min_size.y, node.max_size.y);

    previous_scope_key := context.forbear.scope_key;
    context.forbear.parent_index = index;
    context.forbear.scope_key = node.key;

    if node.style.width.kind == Sizing.Kind.FIT {
        node.size.x = fitting_base(node, Direction.HORIZONTAL);
    }
    if node.style.width.kind != Sizing.Kind.FIXED && isnan(node.style.min_width) {
        node.min_size.x = fitting_base(node, Direction.HORIZONTAL);
    }
    if node.style.height.kind == Sizing.Kind.FIT {
        node.size.y = fitting_base(node, Direction.VERTICAL);
    }
    if node.style.height.kind != Sizing.Kind.FIXED && isnan(node.style.min_height) {
        node.min_size.y = fitting_base(node, Direction.VERTICAL);
    }
    #if false {
        if (isNodeActive()) {
            setCursor(result.ptr.style.cursor);
        }
    }

    return Node_Opening_Data.{
        base_style = previous_base_style,
        scope_key = previous_scope_key,
        parent_index = previous_parent_index,
        node_index = index,
    };
}
close_element :: (using data: Node_Opening_Data) {
    node := *context.forbear.node_trees[context.forbear.frame % 2][node_index];
    node.size.x = clamp(node.size.x, node.min_size.x, node.max_size.x);
    node.size.y = clamp(node.size.y, node.min_size.y, node.max_size.y);

    previous_node := get_previous_node();
    assert(
        previous_node == null || node.state_size == previous_node.state_size,
        "element called state() a different number of times than last frame"
    );

    context.forbear.parent_index = parent_index;
    context.forbear.scope_key = scope_key;
    context.forbear.base_style = base_style;
}
element :: (style := Style.{}, key: u64, body := #code {}) -> s64 #expand {
    opening := open_element(style, key);
    #insert body;
    close_element(opening);
    return opening.node_index;
}
element :: (style := Style.{},
    key := "",
    body := #code {},
    location := #caller_location) -> s64 #expand {
    opening := open_element(style, key, location);
    #insert body;
    close_element(opening);
    return opening.node_index;
}
element :: (body: Code, location := #caller_location) -> s64 #expand {
    return element(Style.{}, "", body, location);
}
element :: (style: Style, body: Code, location := #caller_location) -> s64 #expand {
    return element(style, "", body, location);
}
// This is used by intermediary APIs, such as an adapter or the C ABI.
open_scope :: (key_hash: u64) -> Node_Opening_Data {
    parent_index := context.forbear.parent_index;
    node_tree := *context.forbear.node_trees[context.forbear.frame % 2];
    index := node_tree.count;
    previous_parent_index := parent_index;
    previous_scope_key := context.forbear.scope_key;
    {
        node := Node.{
            parent = parent_index,
            tree = node_tree,
        };
        node.kind = .SCOPE;
        node.key = key_hash;
        array_add(node_tree, node);
        context.forbear.parent_index = index;
        context.forbear.scope_key = key_hash;
    }
    return .{
        parent_index = previous_parent_index,
        scope_key = previous_scope_key,
        node_index = index,
    };
}
// Internal API shared between the overloads of text.
set_node_glyphs :: (node: *Node, content: string) {
    node.shaping_run = shape_text(node.style, content);
    node.glyph_positions = NewArray(node.shaping_run.glyphs.count, Vector2, initialize = false);
    {
        using node.shaping_run;
        pen: Vector2;
        for glyphs {
            if is_hard_linebreak(it) {
                pen.x = 0.0;
                pen.y += line_height;
            }
            node.glyph_positions[it_index] = pen + it.offset;
            pen += it.advance;
        }
    }
    font_units_to_point := get_font_units_to_pixel(node.style.font, node.style.font_size);
    if node.style.width.kind == .FIT {
        node.size.x = node.shaping_run.max_size.x * font_units_to_point;
    } else if node.style.height.kind == .FIT {
        node.size.y = node.shaping_run.max_size.y * font_units_to_point;
    }
    node.min_size = node.shaping_run.min_size * font_units_to_point;
    node.max_size = node.shaping_run.max_size * font_units_to_point;

    if node.parent != -1 {
        parent := context.forbear.node_trees[context.forbear.frame % 2][node.parent];
        if parent.style.cursor == .DEFAULT {
            node.style.cursor = .TEXT;
        }
        node.style.x_justification = parent.style.x_justification;
        node.style.y_justification = parent.style.y_justification;
    }
}
// API used for by the C-ABI and adapters.
text :: (style: Style, content: string, key_hash: u64) -> s64 #expand {
    data := open_element(style, key_hash);
    set_node_glyphs(
        *context.forbear.node_trees[context.forbear.frame % 2][data.node_index],
        content
    );
    close_element(data);
    return data.node_index;
}
// TO-DO: Support building multiple text runs for the same node's glyphs. This is quite important for text-heavy applications might have, say, emphasis on text.
text :: (
    style: Style,
    format: string,
    args: ..Any,
    key := "",
    location := #caller_location
) -> s64 #expand {
    data := open_element(style, key, location);
    content := ifx args.count then sprint(format, ..args) else format;
    set_node_glyphs(
        *context.forbear.node_trees[context.forbear.frame % 2][data.node_index],
        content
    );
    close_element(data);
    return data.node_index;
}
text :: (format: string, args: ..Any, key := "", location := #caller_location) -> s64 #expand {
    return text(Style.{}, format, ..args, key = key, location = location);
}
open_scope :: (key := "", location := #caller_location) -> Node_Opening_Data {
    key_hash: u64;
    if key.count > 0 {
        key_hash = fnv1a_hash(key.data, key.count);
    } else {
        key_hash = fnv1a_hash(*location, size_of(Source_Code_Location));
    }
    if context.forbear.scope_key != U64_MAX {
        key_hash = fnv1a_hash(context.forbear.scope_key, key_hash);
    }
    return open_scope(key_hash);
}
close_scope :: (using opening_data: Node_Opening_Data) {
    previous_node := get_previous_node(include_scopes = true);
    assert(
        previous_node == null || context.forbear.node_trees[context.forbear.frame % 2][node_index].state_size == previous_node.state_size,
        "scope called state() a different number of times than last frame"
    );

    context.forbear.parent_index = parent_index;
    context.forbear.scope_key = scope_key;
}
scope :: (key: string, $body: Code, location := #caller_location) -> body.type #expand {
    opening_data := open_scope(key, location);
    defer close_scope(opening_data);
    #if body.type == void {
        #insert body;
    } else {
        return #insert body;
    }
}
scope :: ($body: Code, location := #caller_location) -> body.type #expand {
    return scope("", body, location);
}

Font :: struct {
    memory: string;

    raster_face: FT_Face;
    shaping_font: kbts_font;
    key: u16;

    // Kept track of so that this can be set during kbts's text shaping
    weight: u16 = U16_MAX;
};
create_font :: (memory: string) -> Font #c_call {
    font: Font;
    font.memory = memory;
    return font;
}
// TO-DO: Handle errors for all the FreeType calls
// TO-DO: How about loading fonts from the person's system instead? We can pick from a set of fonts
// defined as the default fonts for each operating system.
init_font :: (using font: *Font) {
    if context.forbear.freetype_library == null {
        FT_Init_FreeType(*context.forbear.freetype_library);
        #if OS == .LINUX {
            freetype := dlopen("libfreetype.so.6", RTLD_LAZY);
            context.forbear.ft_done_mm_var = xx dlsym(freetype, "FT_Done_MM_Var");
            context.forbear.ft_get_var_design_coordinates = xx dlsym(freetype, "FT_Get_Var_Design_Coordinates");
        }
        no_stem_darkening: FT_Bool = 0;
        FT_Property_Set(
            context.forbear.freetype_library,
            "autofitter".data,
            "no-stem-darkening".data,
            *no_stem_darkening
        );
        // TO-DO: implement subpixel font rendering and auto enable in lower DPI environments to match browser behavior.
        // TO-DO: implement rendering of glyphs with colors like emojis
        //
        // FT_Library_SetLcdFilter(freetype_library, FT_LCD_FILTER_DEFAULT);
    }
    if context.forbear.shaping_context == null {
        // TO-DO(long term): include a custom allocator here
        context.forbear.shaping_context = kbts_CreateShapeContext(null, null);
    }
    FT_New_Memory_Face(
        context.forbear.freetype_library,
        memory.data,
        xx memory.count,
        0,
        *raster_face
    );
    // TO-DO(long term): support more than Unicode here
    assert(raster_face.charmap.encoding == FT_Encoding.UNICODE);
    font.key = context.forbear.font_counter;
    context.forbear.font_counter += 1;
    shaping_font = kbts_FontFromMemory(memory.data, xx memory.count, 0, null, null);
    assert(kbts_FontIsValid(*shaping_font) != 0);
}
set_weight :: (font: *Font, weight: u16) {
    // TO-DO: cache that this was already set so that we can avoid work
    mm: *FT_MM_Var;
    err := FT_Get_MM_Var(font.raster_face, *mm);
    if err != 0 {
        log_error("cannot set weight - font does not support multiple masters. this is most likely not a variable font, doing nothing.");
        return;
    }
    defer {
        #if OS == .LINUX {
            if context.forbear.ft_done_mm_var {
                context.forbear.ft_done_mm_var(context.forbear.freetype_library, mm);
            } else {
                libc_free(mm);
            }
        } else {
            FT_Done_MM_Var(context.forbear.freetype_library, mm);
        }
    }

    coords := NewArray(xx mm.num_axis, FT_Fixed);
    defer free(coords.data);
    #if OS == .LINUX {
        if context.forbear.ft_get_var_design_coordinates {
            context.forbear.ft_get_var_design_coordinates(font.raster_face, mm.num_axis, coords.data);
        } else {
            for i: 0..mm.num_axis - 1 coords[i] = mm.axis[i].def;
        }
    } else {
        FT_Get_Var_Design_Coordinates(font.raster_face, mm.num_axis, coords.data);
    }

    for i: 0..mm.*.num_axis - 1 {
        a := *mm.*.axis[i];
        w: u64 = #char "w";
        g: u64 = #char "g";
        h: u64 = #char "h";
        t: u64 = #char "t";
        wght := (w << 24) | (g << 16) | (h << 8) | t;
        if a.tag == wght {
            coords[i] = xx clamp(cast(s64)weight * 65536, xx a.minimum, xx a.maximum);
            break;
        }
    }
    FT_Set_Var_Design_Coordinates(font.raster_face, mm.num_axis, coords.data);
    font.weight = weight;
}
set_font_size :: (font: *Font, size: u16) {
    // TO-DO: cache that this was already set so that we can avoid work
    FT_Set_Pixel_Sizes(font.raster_face, size, size);
}
round_font_size :: (size: float) -> u16 #expand {
    assert(size <= 0xFFFF, "font sizes need to be packed to u16");
    return xx floor(size + 0.5);
}
get_font_units_to_pixel :: (font: *Font, font_size: float) -> float {
    using context.forbear;
    scale := cast(float) window.scale;
    rounded_font_size := round_font_size(font_size * scale);
    return (cast(float) rounded_font_size) / (cast(float) font.raster_face.units_per_EM) / scale;
}
Raster_Glyph :: struct {
    // Might be null
    bitmap: string;
    left: s32;
    top: s32;
    width: u32;
    height: u32;
    pitch: s32;
};
font_raster_glyph :: (font: *Font, glyph_index: u16, subpixel_bin: s32) -> Raster_Glyph {
    FT_LOAD_TARGET_LIGHT :: 1 << 16;
    hinting: s32 = xx ifx context.forbear.window.scale >= 2 then FT_LOAD_NO_HINTING else FT_LOAD_TARGET_LIGHT;
    delta := FT_Vector.{ x = xx (subpixel_bin * 64 / SUBPIXEL_BINS) };
    FT_Set_Transform(font.raster_face, null, *delta);
    FT_Load_Glyph(font.raster_face, xx glyph_index, FT_LOAD_RENDER | hinting);
    glyph := font.raster_face.glyph;
    // FT_LOAD_RENDER already renders the glyph
    // FT_Render_Glyph(glyph, FT_Render_Mode.NORMAL);
    raster_glyph: Raster_Glyph;
    if glyph.bitmap.buffer != null {
        raster_glyph.bitmap.data = glyph.bitmap.buffer;
        raster_glyph.bitmap.count = xx (abs(glyph.bitmap.pitch) * xx glyph.bitmap.rows);
    }
    raster_glyph.width = glyph.bitmap.width;
    raster_glyph.height = glyph.bitmap.rows;
    raster_glyph.left = glyph.bitmap_left;
    raster_glyph.top = glyph.bitmap_top;
    raster_glyph.pitch = glyph.bitmap.pitch;
    return raster_glyph;
}
Glyph_Atlas_Entry :: struct {
    bearing: Vector2;
    size: Vector2;
    texel_rect: [4]u16;
};
Glyph_Atlas :: struct {
    texture: u32;
    table: Table(u64, Glyph_Atlas_Entry);

    cursor_x: s32;
    cursor_y: s32;
    row_height: s32;
    size: s32 = INITIAL_SIZE;
    scale: float64;

    PADDING :: 1;
    INITIAL_SIZE :: 1024;
    MAX_SIZE :: 4096;
};
SUBPIXEL_BINS :: 4;
glyph_cache_key :: (
    font: *Font,
    glyph_index: u16,
    size: u16,
    weight: u16,
    subpixel_bin: s32
) -> u64 {
    assert(
        weight < 1 << 14,
        "font weights need to fit in 14 bits to leave room for the subpixel bin"
    );
    key := (cast(u64) font.key) << 48;
    key |= (cast(u64) glyph_index) << 32;
    key |= (cast(u64) size) << 16;
    key |= (cast(u64) subpixel_bin) << 14;
    key |= (cast(u64) weight);
    return key;
}
glyph_subpixel_x :: (
    node_x: float,
    glyph_x: float,
    font_units_to_point: float,
    scale: float
) -> pixel_x: float, bin: s32 {
    x := (node_x + glyph_x * font_units_to_point) * scale;
    pixel_x := floor(x);
    bin := cast(s32) floor((x - pixel_x) * SUBPIXEL_BINS + 0.5);
    if bin == SUBPIXEL_BINS {
        pixel_x += 1;
        bin = 0;
    }
    return pixel_x, bin;
}
glyph_atlas_place :: (
    glyph_atlas: *Glyph_Atlas,
    width: s32,
    height: s32
) -> x: s32, y: s32, ok: bool {
    using glyph_atlas;
    if cursor_x + width + PADDING > size {
        cursor_x = 0;
        cursor_y += row_height + PADDING;
        row_height = 0;
    }
    if cursor_y + height + PADDING > size {
        return 0, 0, false;
    }

    x, y := cursor_x, cursor_y;
    cursor_x += width + PADDING;
    row_height = max(row_height, height);
    return x, y, true;
}
glyph_atlas_reset :: (glyph_atlas: *Glyph_Atlas) {
    using glyph_atlas;
    table_reset(*table);
    cursor_x = 0;
    cursor_y = 0;
    row_height = 0;
}
// Doubles the size of the atlas, throwing away everything that was in it
glyph_atlas_grow :: (glyph_atlas: *Glyph_Atlas) -> bool {
    using glyph_atlas;
    if size * 2 > MAX_SIZE return false;

    size *= 2;
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexImage2D(GL_TEXTURE_2D, 0, xx GL_R8, xx size, xx size, 0, GL_RED, GL_UNSIGNED_BYTE, null);
    glyph_atlas_reset(glyph_atlas);
    return true;
}
// Rasterizes every glyph in the node tree that isn't in the atlas yet, returns false if the atlas got full before
// all of them could be placed
glyph_atlas_fill :: () -> bool {
    using context.forbear;
    if glyph_atlas.scale != window.scale {
        glyph_atlas_reset(*glyph_atlas);
        glyph_atlas.scale = window.scale;
    }
    for node: node_trees[frame % 2] if node.kind == .ELEMENT && node.shaping_run.glyphs.count != 0 {
        scale := cast(float) window.scale;
        rounded_font_size := round_font_size(node.style.font_size * scale);
        font_units_to_point := get_font_units_to_pixel(node.style.font, node.style.font_size);
        for glyph: node.shaping_run.glyphs {
            _, subpixel_bin := glyph_subpixel_x(
                node.position.x,
                node.glyph_positions[it_index].x,
                font_units_to_point,
                scale
            );
            atlas_key := glyph_cache_key(
                node.style.font,
                xx glyph.index,
                rounded_font_size,
                node.style.font_weight,
                subpixel_bin
            );
            if table_find_pointer(*glyph_atlas.table, atlas_key) != null continue;

            set_weight(node.style.font, node.style.font_weight);
            set_font_size(node.style.font, rounded_font_size);
            raster := font_raster_glyph(node.style.font, xx glyph.index, subpixel_bin);
            x, y, ok := glyph_atlas_place(*glyph_atlas, xx raster.width, xx raster.height);
            if !ok return false;

            if raster.bitmap.data != null {
                glBindTexture(GL_TEXTURE_2D, glyph_atlas.texture);
                glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
                glPixelStorei(GL_UNPACK_ROW_LENGTH, raster.pitch);
                glTexSubImage2D(
                    GL_TEXTURE_2D,
                    0,
                    x,
                    y,
                    raster.width,
                    raster.height,
                    GL_RED,
                    GL_UNSIGNED_BYTE,
                    raster.bitmap.data
                );
                glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
            }

            new_entry: Glyph_Atlas_Entry;
            new_entry.bearing = .{ xx raster.left, xx -raster.top };
            new_entry.size = .{ xx raster.width, xx raster.height };
            new_entry.texel_rect = .[xx x, xx y, xx (x + cast(s32) raster.width), xx (y + cast(s32) raster.height)];
            table_add(*glyph_atlas.table, atlas_key, new_entry);
        }
    }
    return true;
}

// We redefine the type that's already in bindings because the generate_bindings doesn't generate it
// with enum_flags. Is there a better option?
Break_Flags :: enum_flags s32 {
    DIRECTION :: kbts_break_flags_enum.KBTS_BREAK_FLAG_DIRECTION;
    SCRIPT :: kbts_break_flags_enum.KBTS_BREAK_FLAG_SCRIPT;
    GRAPHEME :: kbts_break_flags_enum.KBTS_BREAK_FLAG_GRAPHEME;
    WORD :: kbts_break_flags_enum.KBTS_BREAK_FLAG_WORD;
    LINE_SOFT :: kbts_break_flags_enum.KBTS_BREAK_FLAG_LINE_SOFT;
    LINE_HARD :: kbts_break_flags_enum.KBTS_BREAK_FLAG_LINE_HARD;
    MANUAL :: kbts_break_flags_enum.KBTS_BREAK_FLAG_MANUAL;
    PARAGRAPH_DIRECTION :: kbts_break_flags_enum.KBTS_BREAK_FLAG_PARAGRAPH_DIRECTION;
    LINE :: kbts_break_flags_enum.KBTS_BREAK_FLAG_LINE;
    ANY :: kbts_break_flags_enum.KBTS_BREAK_FLAG_ANY;
}
Glyph :: struct {
    index: s32;
    text_index: s32;
    break_flags: Break_Flags;

    // All of these are in points units, that means they do not account for the font size, but they
    // do account for the font weight.
    advance: Vector2;
    offset: Vector2;
};
starts_grapheme :: (glyph: Glyph) -> bool { return starts_grapheme(glyph.break_flags); }
starts_grapheme :: (break_flags: Break_Flags) -> bool { return (break_flags & .GRAPHEME) != 0; }
can_wrap_before :: (glyph: Glyph) -> bool { return can_wrap_before(glyph.break_flags); }
can_wrap_before :: (break_flags: Break_Flags) -> bool { return (break_flags & .LINE_SOFT) != 0; }
is_hard_linebreak :: (glyph: Glyph) -> bool { return is_hard_linebreak(glyph.break_flags); }
is_hard_linebreak :: (break_flags: Break_Flags) -> bool { return (break_flags & .LINE_HARD) != 0; }
starts_word :: (glyph: Glyph) -> bool { return starts_word(glyph.break_flags); }
starts_word :: (break_flags: Break_Flags) -> bool { return (break_flags & .WORD) != 0; }
Shaping_Run :: struct {
    text: string;
    glyphs: [..]Glyph;
    ends_with_hard_linebreak: bool;

    //
    // All the properties bellow are in font point units. This means they do not account for the font size, but they do
    // account for the font weight.
    //

    // Distance from line top to the shared baseline
    ascent: float;
    line_height: float;
    min_size: Vector2;
    max_size: Vector2;
};
Shaping_Key :: struct {
    hash: u64;
    font: u16;
    font_weight: u16;
    language: Language;
    text_direction: Text_Direction;
    text_wrapping: Text_Wrapping;
    line_height: Line_Height;
    text: string;
};
shaping_key_hash :: (key: Shaping_Key) -> u32 {
    return cast,trunc(u32) key.hash;
}
shaping_key_equals :: (a: Shaping_Key, b: Shaping_Key) -> bool {
    return a.hash == b.hash
        && a.font == b.font
        && a.font_weight == b.font_weight
        && a.language == b.language
        && a.text_direction == b.text_direction
        && a.text_wrapping == b.text_wrapping
        && a.line_height.kind == b.line_height.kind
        && a.line_height.percentage == b.line_height.percentage
        && a.text == b.text;
}
Shaping_Table :: Table(Shaping_Key, Shaping_Run, shaping_key_hash, shaping_key_equals);
// TO-DO(long-term): Implement our own text shaping. It can be by porting the parts of kbts that
// we're using here, or by writing one of our own.
//
// Possible learning material:
// - https://learn.microsoft.com/en-us/typography/opentype/spec/
// - https://www.youtube.com/watch?v=tVVcMHwQbJs
// - https://www.youtube.com/watch?v=7Tr0ty9-yeQ
shape_text :: (style: Complete_Style, text: string) -> Shaping_Run {
    using context.forbear;
    font := style.font;

    key: Shaping_Key;
    key.font = font.key;
    key.font_weight = style.font_weight;
    key.language = style.language;
    key.text_direction = style.text_direction;
    key.text_wrapping = style.text_wrapping;
    key.line_height = style.line_height;
    key.text = text;
    if key.line_height.kind == .FIXED {
        key.line_height.fixed /= get_font_units_to_pixel(font, style.font_size);
    }
    key.hash = fnv1a_hash(cast(u64) key.font);
    key.hash = fnv1a_hash(cast(u64) key.font_weight, key.hash);
    key.hash = fnv1a_hash(cast(u64) key.language, key.hash);
    key.hash = fnv1a_hash(cast(u64) key.text_direction, key.hash);
    key.hash = fnv1a_hash(cast(u64) key.text_wrapping, key.hash);
    key.hash = fnv1a_hash(cast(u64) key.line_height.kind, key.hash);
    key.hash = fnv1a_hash(cast(u64) (cast(*u32) *key.line_height.percentage).*, key.hash);
    key.hash = fnv1a_hash(text.data, text.count, key.hash);

    shaping_table := *shaping_tables[frame % 2];
    cached_run := table_find_pointer(shaping_table, key);
    if cached_run return cached_run.*;
    cached_run = table_find_pointer(*shaping_tables[1 - frame % 2], key);
    if cached_run {
        glyphs: [..]Glyph;
        array_copy(*glyphs, cached_run.glyphs);
        owned_run := cached_run.*;
        owned_run.text = copy_string(cached_run.text);
        owned_run.glyphs = glyphs;
        key.text = owned_run.text;
        table_add(shaping_table, key, owned_run);
        return owned_run;
    }

    set_weight(font, style.font_weight);
    font_line_height := cast(float) font.raster_face.height;
    text_wrapping := style.text_wrapping;
    shaping_run : Shaping_Run;
    shaping_run.text = copy_string(text);
    if #complete key.line_height.kind == {
        case .PERCENTAGE;
            shaping_run.line_height = font_line_height * key.line_height.percentage;
        case .FIXED;
            shaping_run.line_height = key.line_height.fixed;
    }
    shaping_run.ascent = cast(float) font.raster_face.ascender
                       + (shaping_run.line_height - font_line_height) / 2.0;

    ctx := shaping_context;
    WGHT : u32 : 0x77676874;
    weight := kbts_variation.{ Tag = WGHT, Value = cast(float) font.weight };
    kbts_ShapePushFont2(ctx,
        *font.shaping_font,
        *weight,
        ifx font.weight != U16_MAX then cast(s32)1 else cast(s32)0,
        null);
    defer kbts_ShapePopFont(ctx);

    kbts_ShapeBegin(shaping_context, xx style.text_direction, xx style.language);
    kbts_ShapeUtf8(shaping_context,
        text.data,
        xx text.count,
        xx kbts_user_id_generation_mode_enum.KBTS_USER_ID_GENERATION_MODE_SOURCE_INDEX);
    if font.weight != U16_MAX {
        kbts_ShapePopGlobalVariation(shaping_context, WGHT);
    }
    kbts_ShapeEnd(shaping_context);

    run: kbts_run;
    pen: Vector2;
    // The advance local to this word
    word_advance: Vector2;
    while (kbts_ShapeRun(shaping_context, *run) != 0) {
        shaping_glyph: *kbts_glyph;
        while (kbts_GlyphIteratorNext(*run.Glyphs, *shaping_glyph) != 0) {
            shape_codepoint: kbts_shape_codepoint;
            if kbts_ShapeGetShapeCodepoint(
                shaping_context,
                shaping_glyph.UserIdOrCodepointIndex,
                *shape_codepoint
            ) == 0 {
                log_error(
                    "Could not get original codeopint for glyph with user id %",
                    shaping_glyph.UserIdOrCodepointIndex
                );
                continue;
            }

            advance := Vector2.{ xx shaping_glyph.AdvanceX, xx shaping_glyph.AdvanceY };
            was_hard_line_broken := is_hard_linebreak(cast(Break_Flags) shape_codepoint.BreakFlags);
            if was_hard_line_broken {
                pen.x = 0.0;
                pen.y += shaping_run.line_height;
            }
            is_linebreak_character := array_find(
                s32.[0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029],
                shape_codepoint.Codepoint
            );
            shaping_run.ends_with_hard_linebreak = is_linebreak_character;
            offset := Vector2.{ xx shaping_glyph.OffsetX, xx shaping_glyph.OffsetY };

            glyph: Glyph;
            if (shaping_glyph.UnicodeFlags & xx kbts_unicode_flag_enum.KBTS_UNICODE_FLAG_DEFAULT_IGNORABLE) != 0 || is_linebreak_character {
                // See https://www.unicode.org/L2/L2002/02368-default-ignorable.html.
                //
                // When the glyph is for either a default ignorable, or a hard linebreak (e.g. \n),
                // then we render them as if they were a space with no width.
                glyph.index = xx kbts_CodepointToGlyphId(*font.shaping_font, #char " ");
                advance = {0,0};
                offset = {0,0};
            } else {
                glyph.index = xx shaping_glyph.Id;
            }
            glyph.advance = advance;
            glyph.offset = offset;
            glyph.text_index = xx shape_codepoint.UserId;
            glyph.break_flags = xx shape_codepoint.BreakFlags;
            array_add(*shaping_run.glyphs, glyph);

            pen += advance;
            shaping_run.max_size.x = max(shaping_run.max_size.x, pen.x);
            if text_wrapping == .WORD {
                if     can_wrap_before(cast(Break_Flags) shape_codepoint.BreakFlags)
                    || was_hard_line_broken {
                    word_advance = Vector2.{};
                    shaping_run.max_size.y += shaping_run.line_height;
                }
                if     starts_word(cast(Break_Flags) shape_codepoint.BreakFlags)
                    && !was_hard_line_broken {
                    word_advance += advance;
                }
                shaping_run.min_size.x = max(shaping_run.min_size.x, word_advance.x);
            } else if text_wrapping == .CHARACTER {
                // TO-DO: this should happen by graphemes, not by glyphs!
                shaping_run.min_size.x = max(shaping_run.min_size.x, advance.x);
                shaping_run.max_size.y += shaping_run.line_height;
            } else if text_wrapping == .NONE {
                shaping_run.min_size.x = max(shaping_run.min_size.x, pen.x);
            }
        }
    }
    if shaping_run.ends_with_hard_linebreak {
        pen.y += shaping_run.line_height;
    }
    shaping_run.min_size.y = pen.y + shaping_run.line_height;
    shaping_run.max_size.y = max(shaping_run.min_size.y, shaping_run.max_size.y);

    key.text = shaping_run.text;
    table_add(shaping_table, key, shaping_run);
    return shaping_run;
}

Frame_Arena :: struct {
    allocator: Allocator;
    // two pools, one for each frame that we swap between so that we can keep last frame's node tree
    // and everything allocated
    pools: [2]Flat_Pool;
    current: s64;
};
frame_arena_allocator_proc :: (
    mode: Allocator_Mode,
    requested_size: s64,
    old_size: s64,
    old_memory: *void,
    allocator_data: *void
) -> *void {
    frame_arena := cast(*Frame_Arena) allocator_data;
    return more_efficient_pool_allocator_proc(
        mode,
        requested_size,
        old_size,
        old_memory,
        *frame_arena.pools[frame_arena.current]
    );
}
push_frame_allocator :: (caller := #scope_caller) #expand {
    old_allocator := context.allocator;
    context.allocator = context.forbear.frame_arena.allocator;
    defer,scope(caller) context.allocator = old_allocator;
}

static_state_buffers: [2][16 * 1024 * 1024]u8 #align 16;
static_pool_slots: [256]Pool_Slot;
Forbear :: struct {
    parent_allocator: Allocator;
    frame_arena: *Frame_Arena;

    node_trees: [2]Node_Tree;

    frame: s64;
    delta_time: float;
    last_frame_time: float64;

    parent_index: s64 = -1;
    scope_key: u64 = U64_MAX;
    base_style: Base_Style;

    state_buffers := *static_state_buffers; // taking a pointer here makes this thread-safe, but
    // also lets us keep it in static memory
    pool_slots := *static_pool_slots;
    state_used: s64;

    font_counter: u16;
    freetype_library: FT_Library;
    #if OS == .LINUX {
        ft_done_mm_var: (library: FT_Library, amaster: *FT_MM_Var) -> FT_Error #c_call;
        ft_get_var_design_coordinates: (face: FT_Face, num_coords: FT_UInt, coords: *FT_Fixed) -> FT_Error #c_call;
    }
    shaping_tables: [2]Shaping_Table;
    shaping_context: *kbts_shape_context;

    shader_program: u32;
    shader_vao: u32;
    node_vbo: u32;
    glyph_atlas: Glyph_Atlas;

    window: *Window;
    backend: *Backend;
};
#add_context forbear: *Forbear;
// Expected that this procedure would be called with a non pool allocator.
//
// The glyph atlas's table, the node tree, the measurements and the shaping cache are all allocated
// in the persistent allocator and are never freed. They last the entire lifetime of the program and
// never shrink either.
init_forbear :: (forbear: *Forbear,
    program_frame_arena: *Frame_Arena,
    // TO-DO: currently we're defining the specific backend names to be just one here,
    // but in the long-term we will include multiple backends for each operating
    // system, not one, so we need to handle that in a better way.
    program_backend: *Backend,
    program_window: *Window,
    program_base_style: Base_Style) {
    using forbear;
    context.forbear = forbear;

    window = program_window;
    parent_allocator = context.allocator;
    glyph_atlas.table.allocator = parent_allocator;
    frame_arena = program_frame_arena;
    frame_arena.allocator.proc = frame_arena_allocator_proc;
    frame_arena.allocator.data = frame_arena;

    glEnable(GL_BLEND);
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glEnable(GL_SCISSOR_TEST);

    //
    // ==== node rendering setup ====
    //
    glGenVertexArrays(1, *shader_vao);
    glBindVertexArray(shader_vao);
    glGenBuffers(1, *node_vbo);
    glBindBuffer(GL_ARRAY_BUFFER, node_vbo);

    stride :: size_of(Draw_Instance);
    // `position`
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, stride, cast(*void) 0);
    glVertexAttribDivisor(0, 1);

    // `size`
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, stride, cast(*void) 8);
    glVertexAttribDivisor(1, 1);

    // `color`
    glEnableVertexAttribArray(2);
    glVertexAttribPointer(2, 4, GL_UNSIGNED_BYTE, GL_TRUE, stride, cast(*void) 16);
    glVertexAttribDivisor(2, 1);

    // `kind`
    glEnableVertexAttribArray(3);
    glVertexAttribIPointer(3, 1, GL_UNSIGNED_INT, stride, cast(*void) 20);
    glVertexAttribDivisor(3, 1);

    // `border_color`
    glEnableVertexAttribArray(4);
    glVertexAttribPointer(4, 4, GL_UNSIGNED_BYTE, GL_TRUE, stride, cast(*void) 40);
    glVertexAttribDivisor(4, 1);

    // `border_radius`
    glEnableVertexAttribArray(5);
    glVertexAttribPointer(5, 1, GL_FLOAT, GL_FALSE, stride, cast(*void) 44);
    glVertexAttribDivisor(5, 1);

    // `border_width`
    glEnableVertexAttribArray(6);
    glVertexAttribPointer(6, 4, GL_FLOAT, GL_FALSE, stride, cast(*void) 24);
    glVertexAttribDivisor(6, 1);

    // `texel_rect`
    glEnableVertexAttribArray(7);
    glVertexAttribIPointer(7, 4, GL_UNSIGNED_SHORT, stride, cast(*void) 24);
    glVertexAttribDivisor(7, 1);

    //
    // === node shaders ===
    //
    vertex_shader := compile_shader(GL_VERTEX_SHADER, #string GLSL
        #version 330 core
        layout(location = 0) in vec2 position;
        layout(location = 1) in vec2 size;
        layout(location = 2) in vec4 color;
        layout(location = 3) in uint kind;
        layout(location = 4) in vec4 border_color;
        layout(location = 5) in float border_radius;
        layout(location = 6) in vec4 border_width;
        layout(location = 7) in uvec4 texel_rect;

        uniform vec2 viewport;
        uniform sampler2D atlas;

        out vec2 v_position;
        out vec2 v_size;
        out vec4 v_color;
        out vec4 v_border_width;
        out vec4 v_border_color;
        out float v_border_radius;
        out vec2 v_uv;
        flat out uint v_kind;

        const vec2 corners[6] = vec2[](
          vec2(0, 0), vec2(1, 0), vec2(0, 1),
          vec2(0, 1), vec2(1, 0), vec2(1, 1)
        );

        void main() {
            vec2 corner = corners[gl_VertexID];
            v_position = corner * size.xy;
            v_size = size.xy;
            v_color = vec4(color.rgb * color.a, color.a);
            v_border_width = border_width;
            v_border_color = vec4(border_color.rgb * border_color.a, border_color.a);
            v_border_radius = border_radius;
            v_uv = mix(vec2(texel_rect.xy), vec2(texel_rect.zw), corner) / vec2(textureSize(atlas, 0));
            v_kind = kind;

            gl_Position = vec4((position.xy + corner * size.xy) / viewport * 2.0 - 1.0, 0.0, 1.0);
            gl_Position.y = -gl_Position.y;
        }
GLSL);
    defer glDeleteShader(vertex_shader);
    fragment_shader := compile_shader(GL_FRAGMENT_SHADER, #string GLSL
        #version 330 core

        in vec2 v_position;
        in vec2 v_size;
        in vec4 v_color;
        in vec4 v_border_width;
        in vec4 v_border_color;
        in float v_border_radius;
        in vec2 v_uv;
        flat in uint v_kind;

        uniform sampler2D atlas;

        out vec4 out_color;

        void main() {
            if (v_kind == 1u) {
                out_color = v_color;

                vec2 p = v_position - v_size / 2.0;
                vec2 q = abs(p);
                vec2 circle_center = v_size / 2.0 - v_border_radius;

                float horizontal_width = p.x < 0.0 ? v_border_width.x : v_border_width.y;
                float vertical_width = p.y < 0.0 ? v_border_width.z : v_border_width.w;

                float ellipse_radius_a = max(v_border_radius - horizontal_width, 0);
                float ellipse_radius_b = max(v_border_radius - vertical_width, 0);

                vec2 d = q - circle_center;
                float outer_border_distance = length(d) - v_border_radius;
                float outer_border_coverage = clamp(0.5 - outer_border_distance / fwidth(outer_border_distance), 0.0, 1.0);

                vec2 e = vec2(0.0);
                if (ellipse_radius_a != 0 && ellipse_radius_b != 0) {
                    e = d / vec2(ellipse_radius_a, ellipse_radius_b);
                }
                float inner_border_distance = length(e) - 1;
                float inner_border_coverage = clamp(0.5 - inner_border_distance / fwidth(inner_border_distance), 0.0, 1.0);

                if (d.x > 0.0 && d.y > 0.0) {
                    if (ellipse_radius_a != 0 && ellipse_radius_b != 0) {
                        out_color = mix(v_border_color, v_color, inner_border_coverage);
                    } else {
                        out_color = v_border_color;
                    }

                    out_color *= outer_border_coverage;
                } else {
                    float to_left = v_position.x;
                    float to_top = v_position.y;
                    float to_right = v_size.x - v_position.x;
                    float to_bottom = v_size.y - v_position.y;
                    if (to_left <= v_border_width.x || to_right <= v_border_width.y ||
                        to_top <= v_border_width.z || to_bottom <= v_border_width.w) {
                        out_color = v_border_color;
                    }
                }
            } else if (v_kind == 2u) {
                // TO-DO: handle subpixel rendering
                // TO-DO: handle colored glyphs rendering
                float coverage = texture(atlas, v_uv).r;
                float luminance = dot(v_color.rgb / max(v_color.a, 0.0001), vec3(0.2126, 0.7152, 0.0722));
                float light_on_dark = pow(coverage, 1.0 / 2.2);
                float dark_on_light = 1.0 - pow(1.0 - coverage, 1.0 / 2.2);
                out_color = v_color * mix(dark_on_light, light_on_dark, luminance);
            }
        }
GLSL);
    defer glDeleteShader(fragment_shader);

    shader_program = glCreateProgram();
    glAttachShader(shader_program, vertex_shader);
    glAttachShader(shader_program, fragment_shader);
    glLinkProgram(shader_program);

    status: GLint;
    glGetProgramiv(shader_program, GL_LINK_STATUS, *status);
    if !status {
        log: [1024]u8;
        log_length: GLsizei;
        glGetProgramInfoLog(shader_program, log.count, *log_length, log.data);
        log_error("failed to link program: %\n", to_string(log.data, log_length));
        exit(-1);
    }

    glGenTextures(1, *glyph_atlas.texture);
    glBindTexture(GL_TEXTURE_2D, glyph_atlas.texture);
    // TO-DO: keep track of whether subpixel rendering is enabled to create the texture atlas here accordingly
    glTexImage2D(
        GL_TEXTURE_2D,
        0,
        xx GL_R8,
        xx glyph_atlas.size,
        xx glyph_atlas.size,
        0,
        GL_RED,
        GL_UNSIGNED_BYTE,
        null
    );
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);

    backend = program_backend;
    base_style = program_base_style;
}

//
// ======== frame lifecycle functions ========
//

// Laying out is completely dependent on the fact that the children are appended in the order of parent -> children. If
// we ever change that, laying out completely changes too, at least in the way it traverses things, but the core algorithms
// will remain.
//
// Heavily inspired by Clay distributed under the zlib/libpng license:
// - https://github.com/nicbarker/clay
// - https://www.clay.com/
// - https://www.youtube.com/watch?v=by9lQvpvMIc
layout :: () {
    using context.forbear;
    node_tree := node_trees[frame % 2];
    if node_tree.count > 0 {
        fit_child :: (node: *Node, child: *Node, fit_direction: Direction) {
            preferred_size := get_preferred_size(node, fit_direction);
            child_margin_vector := get(child.style.margin, fit_direction);
            child_margins := child_margin_vector.x + child_margin_vector.y;

            child_size := get(child.size, fit_direction);
            child_min_size := get(child.min_size, fit_direction);
            child_size_contribution := child_margins + child_size;
            child_min_size_contribution := child_margins + ifx fit_direction == .VERTICAL && preferred_size.kind != .GROW then
                max(child_size, child_min_size)
            else
                child_min_size;

            should_accumulate := preferred_size.kind == .FIT || preferred_size.kind == .GROW;

            if node.style.direction == fit_direction {
                if preferred_size.kind == .FIT {
                    add(*node.size, fit_direction, child_size_contribution);
                } else if preferred_size.kind == .GROW {
                    // TO-DO: ensure the max and minimum sizes here
                    if fit_direction == .HORIZONTAL {
                        node.size.x = max(node.size.x,  child_size_contribution
                                                      + fitting_base(node, .HORIZONTAL));
                    } else {
                        node.size.y = max(node.size.y,  child_size_contribution
                                                      + fitting_base(node, .VERTICAL));
                    }
                }
                if should_fit_min(node, fit_direction) {
                    add(*node.min_size, fit_direction, child_min_size_contribution);
                }
            } else {
                // Cross axis fitting
                if should_accumulate {
                    // TO-DO: ensure the max and minimum sizes here
                    set(
                        *node.size,
                        fit_direction,
                        max(
                            child_size_contribution + fitting_base(node, fit_direction),
                            get(node.size, fit_direction)
                        )
                    );
                }
                if should_fit_min(node, fit_direction) {
                    set(*node.min_size, fit_direction, max(
                        child_min_size_contribution + fitting_base(node, fit_direction),
                        get(node.min_size, fit_direction),
                    ));
                }
            }
        }

        {
            //
            // ==== fitting nodes ====
            //
            for <*node: node_tree if     node.kind == .ELEMENT
                                      && node.first_child != -1
                                      && node.shaping_run.glyphs.count == 0 {
                if node.style.width.kind == .FIT {
                    node.size.x = fitting_base(node, .HORIZONTAL);
                }
                if isnan(node.style.min_width) && node.style.width.kind != .FIXED {
                    node.min_size.x = fitting_base(node, .HORIZONTAL);
                }
                if node.style.height.kind == .FIT {
                    node.size.y = fitting_base(node, .VERTICAL);
                }
                if isnan(node.style.min_height) && node.style.height.kind != .FIXED {
                    node.min_size.y = fitting_base(node, .VERTICAL);
                }
                child_index := node.first_child;
                while child_index != -1 {
                    child := *node_tree[child_index];
                    defer child_index = child.next_sibling;
                    if     child.style.placement.kind == .FLOW
                        && (   node.style.width.kind == .FIT
                            || node.style.width.kind == .GROW
                            || should_fit_min(node, .HORIZONTAL)
                            || node.style.height.kind == .FIT
                            || node.style.height.kind == .GROW
                            || should_fit_min(node, .VERTICAL)) {
                        fit_child(node, child, .HORIZONTAL);
                        fit_child(node, child, .VERTICAL);
                    }
                }
                clamp(*node.size, node.min_size, node.max_size);
            }
        }

        EPSILON :: 0.001;
        approximately_equal :: (a: float, b: float) -> bool {
            return abs(a - b) < EPSILON;
        }

        {
            //
            // ==== growing and shrinking nodes ====
            //
            changing: [..]*Node;
            for *node: node_tree if node.kind == .ELEMENT {
                if node.parent == -1 {
                    if node.style.width.kind == .GROW {
                        node.size.x = (cast(float) window.width) / (cast(float) window.scale);
                    }
                    if node.style.height.kind == .GROW {
                        node.size.y = (cast(float) window.height) / (cast(float) window.scale);
                    }
                }
                if node.first_child != -1 && node.shaping_run.glyphs.count == 0 {
                    array_reset_keeping_memory(*changing);
                    layout_direction := node.style.direction;
                    opposite_direction := opposite(layout_direction);
                    // This value is only the initial one, it's modified during the iteration over the children that follows
                    remaining := inner_size(node, layout_direction);

                    // This grows the children of this node. We need to do three visits here:
                    // 1) grow the children on the opposite axis of the layout direction (`Style.direction`)
                    // 2) iteratively grow the children equally in the layout direction
                    // 3) iteratively shrink the children equally in the layout direction
                    child_index := node.first_child;
                    {
                        //
                        // === growing the children ===
                        //
                        while child_index != -1 {
                            child := *node_tree[child_index];
                            defer child_index = child.next_sibling;

                            child.min_size = min(child.min_size, child.max_size);

                            {
                                //
                                // == cross-axis growth ==
                                //
                                child_opposite_margin := get(
                                    child.style.margin,
                                    opposite_direction
                                );
                                available := get(node.size, opposite_direction)
                                           - fitting_base(node, opposite_direction)
                                           - child_opposite_margin.x
                                           - child_opposite_margin.y;
                                preferred_size := get_preferred_size(child, opposite_direction);
                                size := get(child.size, opposite_direction);
                                min_size := get(child.min_size, opposite_direction);
                                max_size := get(child.max_size, opposite_direction);
                                if     preferred_size.kind == .GROW
                                    || (   child.style.placement.kind == .FLOW
                                        && size > available
                                        && min_size < size) {
                                    set(*child.size, opposite_direction, clamp(
                                        available, min_size, max_size
                                    ));
                                }
                            }

                            preferred_size := get_preferred_size(child, layout_direction);
                            child_margin := get(child.style.margin, layout_direction);

                            if     (   child.style.placement.kind == .RELATIVE
                                    || child.style.placement.kind == .FIXED)
                                && preferred_size.kind == .GROW {
                                // Growing child that's placed RELATIVE or FIXED will have a size based on the parent solely without considering its
                                // siblings.
                                available := inner_size(node, layout_direction)
                                           - child_margin.x
                                           - child_margin.y;
                                set(*child.size, layout_direction, clamp(
                                    available,
                                    get(child.min_size, layout_direction),
                                    get(child.max_size, layout_direction),
                                ));
                            } else if child.style.placement.kind == .FLOW {
                                if preferred_size.kind == .GROW && preferred_size.grow > 0.0 {
                                    // We reset the size of the node to 0 so that the division is fair later
                                    set(*child.size, layout_direction, 0);
                                    if get(child.max_size, layout_direction) > 0 {
                                        array_add(*changing, child);
                                    }
                                }
                                remaining -= outer_size(child, layout_direction);
                            }
                        }

                        child_index = node.first_child;
                        // Grow the children equally in the layout direction
                        while remaining > EPSILON && changing.count > 0 {
                            total_factor: float = 0.0;
                            max_to_add: float = FLOAT32_INFINITY;
                            index: s64 = 0;
                            while index < changing.count {
                                child := changing[index];
                                max_size := get(child.max_size, layout_direction);
                                size := get(child.size, layout_direction);
                                if approximately_equal(size, max_size) {
                                    array_unordered_remove_by_index(*changing, index);
                                    // Since the remove moves another child over to this same index, we go to the next iteration with the same index
                                    continue;
                                }
                                preferred_size := get_preferred_size(child, layout_direction);
                                total_factor += preferred_size.grow;
                                max_to_add = min(max_to_add, (  max_size
                                                              - size) / preferred_size.grow);

                                index += 1;
                            }

                            if changing.count > 0 && total_factor > 0 {
                                to_add := min(max_to_add, remaining / total_factor);
                                if to_add > 0.0 {
                                    remaining_before_loop := remaining;
                                    for child: changing {
                                        preferred_size := get_preferred_size(
                                            child,
                                            layout_direction
                                        );
                                        size := get(child.size, layout_direction);
                                        min_size := get(child.min_size, layout_direction);
                                        max_size := get(child.max_size, layout_direction);
                                        clamp_addendum := clamp(size + to_add * preferred_size.grow, min_size, max_size) - size;
                                        add(*child.size, layout_direction, clamp_addendum);
                                        remaining -= clamp_addendum;
                                    }
                                    if approximately_equal(remaining, remaining_before_loop) {
                                        // This means there's a max size constraint that doesn't let more size be added to any of the children
                                        break;
                                    }
                                } else {
                                    break;
                                }
                            } else if total_factor == 0 {
                                break;
                            }
                        }
                    }


                    if remaining < -EPSILON {
                        //
                        // === nodes shrinking ===
                        //
                        // We shrink children so that nodes don't overflow the parent, but fit to the largest size possible that's bigger than
                        // their minimum size
                        array_reset_keeping_memory(*changing);
                        child_index = node.first_child;
                        while child_index != -1 {
                            child := *node_tree[child_index];
                            defer child_index = child.next_sibling;
                            if     child.style.placement.kind == .FLOW
                                && get(child.size, layout_direction) > get(child.min_size, layout_direction) {
                                array_add(*changing, child);
                            }
                        }
                        while remaining < -EPSILON && changing.count > 0 {
                            largest := get(changing[0].size, layout_direction);
                            second_largest: float = 0.0;
                            index := 0;
                            while index < changing.count {
                                child := changing[index];
                                size := get(child.size, layout_direction);
                                min_size := get(child.min_size, layout_direction);
                                if approximately_equal(size, min_size) {
                                    array_unordered_remove_by_index(*changing, index);
                                    if index == 0 && changing.count > 0 {
                                        largest = get(changing[0].size, layout_direction);
                                    }
                                    // Since the remove moves another child over to this same index, we go to the next iteration with the same index
                                    continue;
                                }
                                if size > largest {
                                    largest = size;
                                } else if size > second_largest {
                                    second_largest = size;
                                }
                                index += 1;
                            }
                            if changing.count > 0 {
                                to_subtract:= min(
                                    largest - second_largest,
                                    -remaining / cast(float)changing.count,
                                );
                                if to_subtract == 0 {
                                    to_subtract = -remaining / cast(float)changing.count;
                                }
                                remaining_before_loop := remaining;
                                for child: changing {
                                    old_size := get(child.size, layout_direction);
                                    if approximately_equal(old_size, largest) {
                                        min_size := get(child.min_size, layout_direction);
                                        clamped_reduction := max(old_size - to_subtract, min_size)
                                                           - old_size;
                                        add(*child.size, layout_direction, clamped_reduction);
                                        remaining -= clamped_reduction;
                                    }
                                }
                                if approximately_equal(remaining, remaining_before_loop) {
                                    break;
                                }
                            } else {
                                break;
                            }
                        }
                    }
                }
            }
        }

        {
            //
            // ==== wrapping glyphs ====
            //
            for <*node: node_tree if node.kind == .ELEMENT {
                font_units_to_point := get_font_units_to_pixel(
                    node.style.font,
                    node.style.font_size
                );
                base := Vector2.{
                    node.style.border_width.x.x + node.style.padding.x.x,
                    node.style.border_width.y.x + node.style.padding.y.x,
                } / font_units_to_point;

                if node.shaping_run.glyphs.count > 0 && node.style.text_wrapping != .NONE {
                    using node.shaping_run;
                    positions := node.glyph_positions;
                    Line :: struct { start: s64; end: s64; }
                    lines: [..]Line;
                    line_end := (  node.size.x
                                 - fitting_base(node, .HORIZONTAL)) / font_units_to_point;
                    pen: Vector2;
                    line_start_index: s64 = 0;
                    last_break: s64 = -1;
                    for *glyph: glyphs {
                        if is_hard_linebreak(glyph) && it_index > line_start_index {
                            array_add(*lines, Line.{
                                start = line_start_index,
                                end = it_index - 1,
                            });
                            line_start_index = it_index;
                            pen.x = 0.0;
                            pen.y += line_height;
                            last_break = -1;
                        }

                        if node.style.text_wrapping == {
                            case .CHARACTER; {
                                    if     pen.x + glyph.advance.x > line_end
                                        && it_index > line_start_index {
                                        array_add(*lines, .{
                                            start = line_start_index,
                                            end = it_index - 1,
                                        });
                                        line_start_index = it_index;
                                        pen.x = 0.0;
                                        pen.y += line_height;
                                    }

                                    positions[it_index] = base + pen + glyph.offset;
                                    pen += glyph.advance;
                            }
                            case .WORD; {
                                    if can_wrap_before(glyph) && it_index > line_start_index {
                                        last_break = it_index;
                                    }

                                    if pen.x + glyph.advance.x > line_end && last_break != -1 {
                                        first_word_x := positions[last_break].x;
                                        array_add(*lines, Line.{
                                            start = line_start_index,
                                            end = last_break - 1,
                                        });
                                        line_start_index = last_break;
                                        pen.x = 0.0;
                                        pen.y += line_height;

                                        for reverse_index: last_break..(it_index - 1) {
                                            positions[reverse_index].x -= first_word_x - base.x;
                                            positions[reverse_index].y += line_height;

                                            pen += glyphs[reverse_index].advance;
                                        }
                                        last_break = -1;
                                    }

                                    positions[it_index] = base + pen + glyph.offset;
                                    pen += glyph.advance;
                            }
                        }
                    }
                    if ends_with_hard_linebreak pen.y += line_height;

                    if glyphs.count > 0 {
                        if lines.count > 0 {
                            last_line := lines[lines.count - 1];
                            if last_line.end != glyphs.count - 1 {
                                array_add(*lines, Line.{
                                    start = last_line.end + 1,
                                    end = glyphs.count - 1,
                                });
                            }
                        } else {
                            array_add(*lines, Line.{
                                start = 0,
                                end = glyphs.count - 1,
                            });
                        }
                    }
                    for line: lines {
                        start_x := positions[line.start].x;
                        end_x := positions[line.end].x + glyphs[line.end].advance.x;

                        width := end_x - start_x;
                        line_positions := array_view(positions, line.start,  line.end
                                                                           + 1
                                                                           - line.start);
                        for *position: line_positions {
                            if node.style.x_justification == {
                                case .START;
                                case .CENTER;
                                    position.x += (line_end - width) / 2.0;
                                case .END;
                                    position.x += line_end - width;
                            }
                        }
                    }
                    node.size.y = (pen.y + line_height) * font_units_to_point;
                }
            }
        }

        {
            //
            // ==== refit heights ====
            //
            for <*node: node_tree if node.kind == .ELEMENT {
                if node.first_child != -1 && node.shaping_run.glyphs.count == 0 {
                    if node.style.height.kind == .FIT {
                        node.size.y = fitting_base(node, .VERTICAL);
                    }
                    if isnan(node.style.min_height) && node.style.height.kind != .FIXED {
                        node.min_size.y = fitting_base(node, .VERTICAL);
                    }
                    child_index := node.first_child;
                    while child_index != -1 {
                        child := *node_tree[child_index];
                        defer child_index = child.next_sibling;
                        if     child.style.placement.kind == .FLOW
                            && (   node.style.height.kind == .FIT
                                || node.style.height.kind == .GROW
                                || should_fit_min(node, .VERTICAL)) {
                            fit_child(node, child, .VERTICAL);
                        }
                    }
                }
            }
        }

        {
            //
            // ==== regrowing nodes vertically ====
            //
            changing: [..]*Node;
            for *node: node_tree if node.kind == .ELEMENT {
                if node.parent == -1 {
                    if node.style.height.kind == .GROW {
                        node.size.y = (cast(float) window.height) / (cast(float) window.scale);
                    }
                }
                if node.first_child != -1 && node.shaping_run.glyphs.count == 0 {
                    array_reset_keeping_memory(*changing);
                    layout_direction := node.style.direction;
                    opposite_direction := opposite(layout_direction);
                    // This value is only the initial one, it's modified during the iteration over the children that follows
                    remaining := inner_size(node, layout_direction);

                    // This grows the children of this node. We need to do three visits here:
                    // 1) grow the children on the opposite axis of the layout direction (`Style.direction`)
                    // 2) iteratively grow the children equally in the layout direction
                    // 3) iteratively shrink the children equally in the layout direction
                    child_index := node.first_child;
                    {
                        //
                        // === growing the children ===
                        //
                        while child_index != -1 {
                            child := *node_tree[child_index];
                            defer child_index = child.next_sibling;

                            child.min_size = min(child.min_size, child.max_size);

                            if opposite_direction == .VERTICAL {
                                //
                                // == cross-axis growth ==
                                //
                                child_opposite_margin := get(
                                    child.style.margin,
                                    opposite_direction
                                );
                                available := get(node.size, opposite_direction)
                                           - fitting_base(node, opposite_direction)
                                           - child_opposite_margin.x
                                           - child_opposite_margin.y;
                                preferred_size := get_preferred_size(child, opposite_direction);
                                size := get(child.size, opposite_direction);
                                min_size := get(child.min_size, opposite_direction);
                                max_size := get(child.max_size, opposite_direction);
                                if     preferred_size.kind == .GROW
                                    || (   child.style.placement.kind == .FLOW
                                        && size > available
                                        && min_size < size) {
                                    set(*child.size, opposite_direction, clamp(
                                        available, min_size, max_size
                                    ));
                                }
                            }

                            if layout_direction == .VERTICAL {
                                preferred_size := get_preferred_size(child, layout_direction);
                                child_margin := get(child.style.margin, layout_direction);

                                if     (   child.style.placement.kind == .RELATIVE
                                        || child.style.placement.kind == .FIXED)
                                    && preferred_size.kind == .GROW {
                                    // Growing child that's placed RELATIVE or FIXED will have a size based on the parent solely without considering its
                                    // siblings.
                                    available := inner_size(node, layout_direction)
                                               - child_margin.x
                                               - child_margin.y;
                                    set(*child.size, layout_direction, clamp(
                                        available,
                                        get(child.min_size, layout_direction),
                                        get(child.max_size, layout_direction),
                                    ));
                                } else if child.style.placement.kind == .FLOW {
                                    if preferred_size.kind == .GROW && preferred_size.grow > 0.0 {
                                        // We reset the size of the node to 0 so that the division is fair later
                                        set(*child.size, layout_direction, 0);
                                        if get(child.max_size, layout_direction) > 0 {
                                            array_add(*changing, child);
                                        }
                                    }
                                    remaining -= outer_size(child, layout_direction);
                                }
                            }
                        }

                        if layout_direction == .VERTICAL {
                            child_index = node.first_child;
                            // Grow the children equally in the layout direction
                            while remaining > EPSILON && changing.count > 0 {
                                total_factor: float = 0.0;
                                max_to_add: float = FLOAT32_INFINITY;
                                index: s64 = 0;
                                while index < changing.count {
                                    child := changing[index];
                                    max_size := get(child.max_size, layout_direction);
                                    size := get(child.size, layout_direction);
                                    if approximately_equal(size, max_size) {
                                        array_unordered_remove_by_index(*changing, index);
                                        // Since the remove moves another child over to this same index, we go to the next iteration with the same index
                                        continue;
                                    }
                                    preferred_size := get_preferred_size(child, layout_direction);
                                    total_factor += preferred_size.grow;
                                    max_to_add = min(max_to_add, (  max_size
                                                                  - size) / preferred_size.grow);

                                    index += 1;
                                }

                                if changing.count > 0 && total_factor > 0 {
                                    to_add := min(max_to_add, remaining / total_factor);
                                    if to_add > 0.0 {
                                        remaining_before_loop := remaining;
                                        for child: changing {
                                            preferred_size := get_preferred_size(
                                                child,
                                                layout_direction
                                            );
                                            size := get(child.size, layout_direction);
                                            min_size := get(child.min_size, layout_direction);
                                            max_size := get(child.max_size, layout_direction);
                                            clamp_addendum := clamp(size + to_add * preferred_size.grow, min_size, max_size) - size;
                                            add(*child.size, layout_direction, clamp_addendum);
                                            remaining -= clamp_addendum;
                                        }
                                        if approximately_equal(remaining, remaining_before_loop) {
                                            // This means there's a max size constraint that doesn't let more size be added to any of the children
                                            break;
                                        }
                                    } else {
                                        break;
                                    }
                                } else if total_factor == 0 {
                                    break;
                                }
                            }
                        }
                    }
                    // TO-DO: should we shrink nodes here again? If we indeed decide to do this, the minimum sizes for
                    // wrapped text should also change, otherwise this will reduce the wrapped text's height again after
                    // it wrapped and increased.
                }
            }
        }

        {
            //
            // === place nodes and justifying them in both directions ===
            //
            place_at_corner :: (
                corner: Corner,
                offset: Vector2,
                origin: Vector2,
                area: Vector2,
                size: Vector2
            ) -> Vector2 {
                result := origin + offset;
                if     corner == .TOP_RIGHT
                    || corner == .BOTTOM_RIGHT result.x = origin.x + area.x - size.x - offset.x;
                if     corner == .BOTTOM_LEFT
                    || corner == .BOTTOM_RIGHT result.y = origin.y + area.y - size.y - offset.y;
                return result;
            }
            viewport := get_viewport_size();
            for *node: node_tree if node.kind == .ELEMENT {
                if node.parent == -1 {
                    if node.style.placement.kind == {
                        case .FLOW;
                            node.position = node.style.translate;
                            node.position.x += node.style.margin.x.x;
                            node.position.y += node.style.margin.y.x;
                        case .FIXED;
                            node.position = place_at_corner(node.style.placement.corner, node.style.placement.fixed, .{}, viewport, node.size) + node.style.translate;
                        case .RELATIVE;
                            margin := node.style.margin;
                            node.position = place_at_corner(
                                node.style.placement.corner,
                                node.style.placement.relative,
                                .{ margin.x.x, margin.y.x },
                                  viewport
                                - Vector2.{ margin.x.x + margin.x.y, margin.y.x + margin.y.y },
                                node.size,
                            ) + node.style.translate;
                    }
                }
                if node.first_child != -1 {
                    base := node.position + Vector2.{
                        node.style.border_width.x.x + node.style.padding.x.x,
                        node.style.border_width.y.x + node.style.padding.y.x,
                    };

                    // TO-DO: when the direction is horizontal, we should also handle node overflow wrapping here.
                    pen := base;
                    direction := node.style.direction;
                    opposite_direction := opposite(node.style.direction);

                    child_index := node.first_child;
                    while child_index != -1 {
                        child := *node_tree[child_index];
                        if child.style.placement.kind == {
                            case .FIXED;
                                child.position = place_at_corner(child.style.placement.corner, child.style.placement.fixed, .{}, viewport, child.size) + child.style.translate;
                            case .RELATIVE;
                                child.position = place_at_corner(child.style.placement.corner, child.style.placement.relative, node.position, node.size, child.size) + child.style.translate;
                            case .FLOW;
                                margin := get(child.style.margin, direction);
                                add(*pen, direction, margin.x);
                                child.position = pen
                                               + child.style.translate
                                               + node.style.children_offset;
                                add(*pen, direction, get(child.size, direction) + margin.y);
                                opposite_margin := get(child.style.margin, opposite_direction);
                                set(*node.content_size, opposite_direction, max(
                                    get(node.content_size, opposite_direction),
                                      opposite_margin.x
                                    + get(child.size, opposite_direction)
                                    + opposite_margin.y,
                                ));
                        }
                        child_index = child.next_sibling;
                    }

                    content_size := get(pen, direction) - get(base, direction);
                    set(*node.content_size, direction, content_size);
                    available := get(node.size, direction) - fitting_base(node, direction);
                    justification := get_justification(node, direction);
                    offset: float;
                    if justification == {
                        case .CENTER;
                            offset = (available - content_size) / 2.0;
                        case .END;
                            offset = available - content_size;
                    };

                    available_opposite := get(node.size, opposite_direction)
                                        - fitting_base(node, opposite_direction);
                    justification_opposite := get_justification(node, opposite_direction);
                    child_index = node.first_child;
                    while child_index != -1 {
                        child := *node_tree[child_index];
                        if child.style.placement.kind == .FLOW {
                            if justification_opposite == {
                                case .CENTER;
                                    add(*child.position, opposite_direction, (available_opposite - get(child.size, opposite_direction)) / 2.0);
                                case .END;
                                    add(*child.position, opposite_direction, available_opposite - get(child.size, opposite_direction));
                            };
                            add(*child.position, direction, offset);
                        }
                        child_index = child.next_sibling;
                    }
                }
            }
        }
    }
}
Draw_Instance :: struct {
    Draw_Instance_Kind :: enum u32 {
        NODE :: 1;
        GLYPH :: 2;
    };

    position: Vector2;
    size: Vector2;
    color: u32;
    kind: Draw_Instance_Kind;

    // Node
    border_width: Vector4;
    border_color: u32;
    border_radius: float;

    // Glyph
    #overlay (border_width) texel_rect: [4]u16;
};
#assert size_of(Draw_Instance) == 48;
rgba8 :: (color: Vector4) -> u32 {
    r := cast(u32) (clamp(color.x, 0.0, 1.0) * 255.0 + 0.5);
    g := cast(u32) (clamp(color.y, 0.0, 1.0) * 255.0 + 0.5);
    b := cast(u32) (clamp(color.z, 0.0, 1.0) * 255.0 + 0.5);
    a := cast(u32) (clamp(color.w, 0.0, 1.0) * 255.0 + 0.5);
    return r | (g << 8) | (b << 16) | (a << 24);
}
Clipping_Interval :: struct {
    // Format: [x, y, width, height].
    // Framebuffer pixels, with x and y from the lower-left corner, which is what glScissor expects.
    rectangle: Vector4;
    start: s64;
    count: s64;
};
gather_draw_instances :: () -> draw_instances: []Draw_Instance, clipping_intervals: [..]Clipping_Interval {
    using context.forbear;
    z_buckets: [..]u32;
    instance_count: s64;
    node_tree := node_trees[frame % 2];
    array_reserve(*z_buckets, node_tree.count);
    for node: node_tree if node.kind == .ELEMENT {
        if node.z >= z_buckets.count {
            array_resize(*z_buckets, node.z + 1);
        }
        z_buckets[node.z] += xx (1 + node.shaping_run.glyphs.count);
        instance_count += 1 + node.shaping_run.glyphs.count;
    }

    draw_instances := NewArray(instance_count, Draw_Instance, false);
    clipping_rectangles := NewArray(instance_count, Vector4, false);

    offset: u32;
    for *start: z_buckets {
        count := start.*;
        start.* = xx offset;
        offset += count;
    }
    assert(offset == draw_instances.count);

    for *node: node_tree if node.kind == .ELEMENT {
        instance: Draw_Instance;
        {
            using instance;
            kind = .NODE;
            scale := cast(float) window.scale;
            start := Vector2.{ floor(  node.position.x * scale
                                     + 0.5), floor(node.position.y * scale + 0.5) };
            end := Vector2.{
                floor((node.position.x + node.size.x) * scale + 0.5),
                floor((node.position.y + node.size.y) * scale + 0.5),
            };
            position = start / scale;
            size = (end - start) / scale;
            // TO-DO: write out the instance gathering for the other types of backgrounds
            if node.style.background.kind == .COLOR {
                color = rgba8(node.style.background.color);
            }
            border_width = Vector4.{
                node.style.border_width.x.x, // Left
                node.style.border_width.x.y, // Right
                node.style.border_width.y.x, // Top
                node.style.border_width.y.y  // Bottom
            };
            for *border_width.component {
                if it.* > 0 then it.* = max(1.0, floor(it.* * scale)) / scale;
            }
            border_color = rgba8(node.style.border_color);
            border_radius = min(node.style.border_radius, min(node.size.x, node.size.y));
        }
        draw_instance_index := z_buckets[node.z];
        inherited_clipping_rectangle := Vector4.{
            0,
            0,
            cast(float) (window.width / window.scale),
            cast(float) (window.height / window.scale),
        };
        if node.parent != -1 {
            inherited_clipping_rectangle = node_tree[node.parent].clipping_rectangle;
        }
        node.clipping_rectangle = inherited_clipping_rectangle;
        if node.style.overflow == .HIDDEN {
            a := inherited_clipping_rectangle;
            x0 := max(a.x, node.position.x);
            y0 := max(a.y, node.position.y);
            x1 := min(a.x + a.z, node.position.x + node.size.x);
            y1 := min(a.y + a.w, node.position.y + node.size.y);
            node.clipping_rectangle = .{x0, y0, max(0.0, x1 - x0), max(0.0, y1 - y0)};
        }
        clipping_rectangles[draw_instance_index] = inherited_clipping_rectangle;
        draw_instances[draw_instance_index] = instance;
        z_buckets[node.z] += 1;

        if node.shaping_run.glyphs.count != 0 {
            scale := cast(float) window.scale;
            rounded_font_size := round_font_size(node.style.font_size * scale);
            font_units_to_point := get_font_units_to_pixel(node.style.font, node.style.font_size);

            for glyph: node.shaping_run.glyphs {
                glyph_position := node.glyph_positions[it_index];
                pixel_x, subpixel_bin := glyph_subpixel_x(
                    node.position.x,
                    glyph_position.x,
                    font_units_to_point,
                    scale
                );
                atlas_key := glyph_cache_key(
                    node.style.font,
                    xx glyph.index,
                    rounded_font_size,
                    node.style.font_weight,
                    subpixel_bin
                );
                entry := table_find_pointer(*glyph_atlas.table, atlas_key);

                instance: Draw_Instance;
                instance.kind = .GLYPH;
                // The entry is only missing if the atlas is full at its maximum size, the instance was already
                // counted in the z buckets though, so it's left with no size
                if entry != null {
                    using instance;
                    baseline_y := node.position.y
                                + (  node.shaping_run.ascent
                                   + glyph_position.y) * font_units_to_point;
                    position.x = (pixel_x + entry.bearing.x) / scale;
                    position.y = (floor(baseline_y * scale + 0.5) + entry.bearing.y) / scale;
                    size = entry.size / scale;
                    color = rgba8(node.style.color);
                    texel_rect = entry.texel_rect;
                }
                draw_instance_index = z_buckets[node.z];
                draw_instances[draw_instance_index] = instance;
                clipping_rectangles[draw_instance_index] = node.clipping_rectangle;
                z_buckets[node.z] += 1;
            }
        }
    }
    scale := cast(float) window.scale;
    clipping_intervals: [..]Clipping_Interval;
    array_reserve(*clipping_intervals, clipping_rectangles.count);
    for clipping_rectangles {
        x0 := floor(it.x * scale);
        y0 := floor(it.y * scale);
        x1 := ceil((it.x + it.z) * scale);
        y1 := ceil((it.y + it.w) * scale);
        rect := Vector4.{x0, (cast(float) window.height) - y1, x1 - x0, y1 - y0};
        if clipping_intervals.count > 0 && peek(clipping_intervals).rectangle == rect {
            peek_pointer(clipping_intervals).count += 1;
        } else {
            array_add(*clipping_intervals, {
                rectangle = rect,
                start = it_index,
                count = 1,
            });
        }
    }
    return draw_instances, clipping_intervals;
}
draw :: (clearing_color := Vector4.{1.0, 1.0, 1.0, 1.0}) {
    using context.forbear;
    #if OS == .MACOS {
        if backend.attached_view != window.view {
            set_object(backend.gl_context, selectors.setView_, window.view);
            backend.attached_view = window.view;
        }
    } else #if OS == .LINUX {
        glBindFramebuffer(GL_FRAMEBUFFER, window.buffers[window.current].fbo);
    }

    glViewport(0, 0, xx window.width, xx window.height);
    glScissor(0, 0, xx window.width, xx window.height);
    glClearColor(clearing_color.x, clearing_color.y, clearing_color.z, clearing_color.w);
    glClear(GL_COLOR_BUFFER_BIT);

    // Every glyph has to be in the atlas before any of the instances are gathered, so that resetting or growing
    // the atlas can't invalidate UV's that were already written out
    if !glyph_atlas_fill() {
        // Glyphs that aren't used anymore may be what's filling it up, so start over with only this frame's
        glyph_atlas_reset(*glyph_atlas);
        while !glyph_atlas_fill() {
            if !glyph_atlas_grow(*glyph_atlas) {
                log_error(
                    "the glyph atlas is full at its maximum size of %, some glyphs will not be rendered",
                    Glyph_Atlas.MAX_SIZE
                );
                break;
            }
        }
    }

    draw_instances, clipping_intervals := gather_draw_instances();

    viewport_size := get_viewport_size();

    glUseProgram(shader_program);
    glUniform2f(glGetUniformLocation(shader_program, "viewport"), viewport_size.x, viewport_size.y);
    glBindVertexArray(shader_vao);
    glBindBuffer(GL_ARRAY_BUFFER, node_vbo);
    glBufferData(
        GL_ARRAY_BUFFER,
        draw_instances.count * size_of(Draw_Instance),
        draw_instances.data,
        GL_STREAM_DRAW
    );
    glActiveTexture(GL_TEXTURE0);
    glBindTexture(GL_TEXTURE_2D, glyph_atlas.texture);
    for interval: clipping_intervals {
        glScissor(
            xx interval.rectangle.x,
            xx interval.rectangle.y,
            xx interval.rectangle.z,
            xx interval.rectangle.w
        );
        if gl.glDrawArraysInstancedBaseInstance != null {
            glDrawArraysInstancedBaseInstance(
                GL_TRIANGLES,
                0,
                6,
                xx interval.count,
                xx interval.start
            );
        } else {
            stride :: size_of(Draw_Instance);
            base := interval.start * stride;
            glVertexAttribPointer (0, 2, GL_FLOAT, GL_FALSE, stride, cast(*void) (base + 0));
            glVertexAttribPointer (1, 2, GL_FLOAT, GL_FALSE, stride, cast(*void) (base + 8));
            glVertexAttribPointer (2, 4, GL_UNSIGNED_BYTE, GL_TRUE, stride, cast(*void) (  base
                                                                                         + 16));
            glVertexAttribIPointer(3, 1, GL_UNSIGNED_INT, stride, cast(*void) (base + 20));
            glVertexAttribPointer (4, 4, GL_UNSIGNED_BYTE, GL_TRUE, stride, cast(*void) (  base
                                                                                         + 40));
            glVertexAttribPointer (5, 1, GL_FLOAT, GL_FALSE, stride, cast(*void) (base + 44));
            glVertexAttribPointer (6, 4, GL_FLOAT, GL_FALSE, stride, cast(*void) (base + 24));
            glVertexAttribIPointer(7, 4, GL_UNSIGNED_SHORT, stride, cast(*void) (base + 24));
            glDrawArraysInstanced(GL_TRIANGLES, 0, 6, xx interval.count);
        }
    }

    #if OS == .WINDOWS {
        SwapBuffers(window.hdc);
        if frame == 3 {
            SetProcessWorkingSetSize(GetCurrentProcess(), U64_MAX, U64_MAX);
        }
        if EXIT_ON_FIRST_FRAME {
            glFinish();
            window.running = false;
        }
    } else #if OS == .MACOS {
        objc_send(backend.gl_context, selectors.flushBuffer);
        if EXIT_ON_FIRST_FRAME {
            glFinish();
            window.running = false;
        }
    } else #if OS == .LINUX {
        glFlush();

        send_wayland_message(
            *backend.connection,
            window.wl_surface_id,
            Wl_Surface_Request_Attach.{ buffer = window.buffers[window.current].wl_buffer_id, x = 0, y = 0 }
        );
        send_wayland_message(
            *backend.connection,
            window.wl_surface_id,
            Wl_Surface_Request_Damage_Buffer.{ x = 0, y = 0, width = window.width, height = window.height }
        );
        window.wl_frame_callback_id = new_wayland_client_object(*backend.connection, .WL_CALLBACK);
        send_wayland_message(*backend.connection, window.wl_surface_id, Wl_Surface_Request_Frame.{
            callback = window.wl_frame_callback_id,
        });
        window.waiting_for_vblank = true;
        window.buffers[window.current].busy = true;
        send_wayland_message(
            *backend.connection,
            window.wl_surface_id,
            Wl_Surface_Request_Commit.{}
        );
        window.current = (window.current + 1) % 2;
    }
}
// I really dislike the fact we have this function and its naming. It's doing lots of things right
// now, but none of them are described in the name.
prepare_for_next_frame :: () {
    using context.forbear;
    now := seconds_since_init();
    delta_time = xx min(now - last_frame_time, 1.0 / 30.0);
    last_frame_time = now;

    window.keyboard_state.events.count = 0;
    window.text.count = 0;
    window.mouse_state.scroll_delta = Vector2.{0.0, 0.0};
    memset(*window.mouse_state.released, 0, size_of(type_of(window.mouse_state.released)));
    memset(*window.mouse_state.pressed, 0, size_of(type_of(window.mouse_state.pressed)));

    cursor := Cursor.DEFAULT;
    if window.mouse_state.inside {
        // TO-DO(bug): This is not taking node clipping into account. So a node that's clipped is
        // affecting the cursor shown.
        mouse := window.mouse_state.position;
        top_z := 0;
        for node: node_trees[frame % 2] if node.kind == .ELEMENT {
            inside := mouse.x >= node.position.x
                   && mouse.x <= node.position.x + node.size.x
                   && mouse.y >= node.position.y
                   && mouse.y <= node.position.y + node.size.y;
            if inside && node.z >= top_z {
                top_z = node.z;
                cursor = node.style.cursor;
            }
        }
    }
    set_cursor(cursor);

    #if OS == .LINUX {
        using window.keyboard_state;
        if repeating_key_code != 0 {
            while now >= next_repeat {
                add_key_event(*events, .REPEATED, repeating_key);
                utf8: [64]u8;
                append_text(
                    key_text(backend.connection.key_state, repeating_key_code, utf8),
                    *window.text,
                    window.text_buffer
                );
                next_repeat += 1.0 / repeat_rate;
            }
        }
    }
    state_used = 0;

    for *slot: pool_slots.* {
        if slot.pool.memory_base == null break;
        if slot.used && slot.last_frame != frame {
            if slot.pool.current_point != slot.pool.memory_base {
                #if OS == .WINDOWS {
                    DiscardVirtualMemory(slot.pool.memory_base, cast(u64) ((slot.pool.current_point - slot.pool.memory_base + 4095) & ~4095));
                } else {
                    madvise(slot.pool.memory_base, cast(u64) (slot.pool.current_point - slot.pool.memory_base), MADV_DONTNEED);
                }
            }
            reset(*slot.pool);
            slot.used = false;
        }
    }


    frame_arena.current = 1 - frame_arena.current;
    reset(*frame_arena.pools[frame_arena.current]);
    reset_temporary_storage();

    // this was the previous node tree, but they're going to be swapped now
    node_trees[1 - frame % 2] = Node_Tree.{};
    array_reserve(*node_trees[1 - frame % 2], node_trees[frame % 2].count);
    shaping_tables[1 - frame % 2] = Shaping_Table.{};
    if shaping_tables[frame % 2].count > 0 {
        table_ensure_space(*shaping_tables[1 - frame % 2], shaping_tables[frame % 2].count);
    }

    assert(
        parent_index == -1,
        "frame % ended with parent_index %, something was left open",
        frame,
        parent_index
    );
    frame += 1;
}
