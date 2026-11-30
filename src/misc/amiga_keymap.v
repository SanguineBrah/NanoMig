/*
 amiga_keymap.v
 
 table to translate from FPGA Compantions key codes into
 Amiga key codes. The incoming FPGA Companion codes
 are mainly the USB HID key codes with the modifier keys
 mapped into the 0x68+ range.
*/

module keymap (
  input [6:0]  code,
  output reg [6:0] amiga
);

// all codes are distinct, so a parallel case gives exactly what the
// first-match ?: chain did, but needs far fewer LUTs
always @(*) begin
  case (code)

    // 00: NoEvent
    // 01: Overrun Error
    // 02: POST fail
    // 03: ErrorUndefined
    // characters
    7'h04: amiga = 7'h20;   // 04: a
    7'h05: amiga = 7'h35;   // 05: b
    7'h06: amiga = 7'h33;   // 06: c
    7'h07: amiga = 7'h22;   // 07: d
    7'h08: amiga = 7'h12;   // 08: e
    7'h09: amiga = 7'h23;   // 09: f
    7'h0a: amiga = 7'h24;   // 0a: g
    7'h0b: amiga = 7'h25;   // 0b: h
    7'h0c: amiga = 7'h17;   // 0c: i
    7'h0d: amiga = 7'h26;   // 0d: j
    7'h0e: amiga = 7'h27;   // 0e: k
    7'h0f: amiga = 7'h28;   // 0f: l
    7'h10: amiga = 7'h37;   // 10: m
    7'h11: amiga = 7'h36;   // 11: n
    7'h12: amiga = 7'h18;   // 12: o
    7'h13: amiga = 7'h19;   // 13: p
    7'h14: amiga = 7'h10;   // 14: q
    7'h15: amiga = 7'h13;   // 15: r
    7'h16: amiga = 7'h21;   // 16: s
    7'h17: amiga = 7'h14;   // 17: t
    7'h18: amiga = 7'h16;   // 18: u
    7'h19: amiga = 7'h34;   // 19: v
    7'h1a: amiga = 7'h11;   // 1a: w
    7'h1b: amiga = 7'h32;   // 1b: x
    7'h1c: amiga = 7'h15;   // 1c: y
    7'h1d: amiga = 7'h31;   // 1d: z

    // top number key row
    7'h1e: amiga = 7'h01;   // 1e: 1
    7'h1f: amiga = 7'h02;   // 1f: 2
    7'h20: amiga = 7'h03;   // 20: 3
    7'h21: amiga = 7'h04;   // 21: 4
    7'h22: amiga = 7'h05;   // 22: 5
    7'h23: amiga = 7'h06;   // 23: 6
    7'h24: amiga = 7'h07;   // 24: 7
    7'h25: amiga = 7'h08;   // 25: 8
    7'h26: amiga = 7'h09;   // 26: 9
    7'h27: amiga = 7'h0a;   // 27: 0

    // other keys
    7'h28: amiga = 7'h44;   // 28: return
    7'h29: amiga = 7'h45;   // 29: esc
    7'h2a: amiga = 7'h41;   // 2a: backspace
    7'h2b: amiga = 7'h42;   // 2b: tab		  
    7'h2c: amiga = 7'h40;   // 2c: space

    7'h2d: amiga = 7'h0b;   // 2d: -
    7'h2e: amiga = 7'h0c;   // 2e: =
    7'h2f: amiga = 7'h1a;   // 2f: [			  
    7'h30: amiga = 7'h1b;   // 30: ]
    7'h31: amiga = 7'h0d;   // 31: backslash 
    7'h32: amiga = 7'h2b;   // 32: EUR-1
    7'h33: amiga = 7'h29;   // 33: ;
    7'h34: amiga = 7'h2a;   // 34: ' 
    7'h35: amiga = 7'h00;   // 35: `
    7'h36: amiga = 7'h38;   // 36: :
    7'h37: amiga = 7'h39;   // 37: .
    7'h38: amiga = 7'h3a;   // 38: /
    7'h39: amiga = 7'h62;   // 39: caps lock

    // function keys
    7'h3a: amiga = 7'h50;   // 3a: F1
    7'h3b: amiga = 7'h51;   // 3b: F2
    7'h3c: amiga = 7'h52;   // 3c: F3
    7'h3d: amiga = 7'h53;   // 3d: F4
    7'h3e: amiga = 7'h54;   // 3e: F5
    7'h3f: amiga = 7'h55;   // 3f: F6
    7'h40: amiga = 7'h56;   // 40: F7
    7'h41: amiga = 7'h57;   // 41: F8
    7'h42: amiga = 7'h58;   // 42: F9
    7'h43: amiga = 7'h59;   // 43: F10
    // 44: F11
    // 45: F12

    // 46: PrtScr
    // 47: Scroll Lock
    // 48: Pause
    7'h49: amiga = 7'h5f;   // 49: Insert (also mapped to End)
    7'h4a: amiga = 7'h5a;   // 4a: Home -> KP-(
    7'h4b: amiga = 7'h5b;   // 4b: PageUp -> KP-)
    7'h4c: amiga = 7'h46;   // 4c: Delete
    7'h4d: amiga = 7'h5f;   // 4d: End -> HELP
    7'h4e: amiga = 7'h67;   // 4e: PageDown -> Right-Amiga

    // cursor keys
    7'h4f: amiga = 7'h4e;   // 4f: right
    7'h50: amiga = 7'h4f;   // 50: left
    7'h51: amiga = 7'h4d;   // 51: down
    7'h52: amiga = 7'h4c;   // 52: up

    // 53: Num Lock

    // keypad
    7'h54: amiga = 7'h5c;   // 54: KP /
    7'h55: amiga = 7'h5d;   // 55: KP *
    7'h56: amiga = 7'h4a;   // 56: KP -
    7'h57: amiga = 7'h5e;   // 57: KP +
    7'h58: amiga = 7'h43;   // 58: KP Enter
    7'h59: amiga = 7'h1d;   // 59: KP 1
    7'h5a: amiga = 7'h1e;   // 5a: KP 2
    7'h5b: amiga = 7'h1f;   // 5b: KP 3
    7'h5c: amiga = 7'h2d;   // 5c: KP 4
    7'h5d: amiga = 7'h2e;   // 5d: KP 5
    7'h5e: amiga = 7'h2f;   // 5e: KP 6
    7'h5f: amiga = 7'h3d;   // 5f: KP 7
    7'h60: amiga = 7'h3e;   // 60: KP 8
    7'h61: amiga = 7'h3f;   // 61: KP 9
    7'h62: amiga = 7'h0f;   // 62: KP 0
    7'h63: amiga = 7'h3c;   // 63: KP .
    7'h64: amiga = 7'h2b;   // 64: EUR-2

    // remapped modifier keys
    7'h68: amiga = 7'h63;   // left ctrl
    7'h69: amiga = 7'h60;   // left shift
    7'h6a: amiga = 7'h64;   // left alt
    7'h6b: amiga = 7'h66;   // left meta
    // right ctrl
    7'h6d: amiga = 7'h61;   // right shift
    7'h6e: amiga = 7'h65;   // right alt
    7'h6f: amiga = 7'h67;   // right meta

    default: amiga = 7'h7f;
  endcase
end   

endmodule
  
