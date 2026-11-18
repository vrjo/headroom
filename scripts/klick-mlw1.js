ObjC.import('CoreGraphics');
function run(argv) {
    var p = {x: parseFloat(argv[0]), y: parseFloat(argv[1])};
    $.CGWarpMouseCursorPosition(p);
    delay(0.2);
    var d = $.CGEventCreateMouseEvent($(), $.kCGEventLeftMouseDown, p, 0);
    $.CGEventPost($.kCGHIDEventTap, d);
    delay(0.08);
    var u = $.CGEventCreateMouseEvent($(), $.kCGEventLeftMouseUp, p, 0);
    $.CGEventPost($.kCGHIDEventTap, u);
}
