// SPDX-License-Identifier: GPL-2.0-or-later
// Physical LLAPI controller -> SNES pad and optional NTT keypad. Raw button
// numbers are zero-based; provenance and the native serial contract are in
// llapi/CONTROLLER_PROFILES.md. Numeric keys never become pad/system actions.
module snes_llapi_profile (
    input wire [7:0] controller_type,
    input wire [31:0] buttons,
    input wire [71:0] analog,
    output reg [11:0] joystick,
    output reg [11:0] owned,
    output reg [14:0] keypad,
    output reg keypad_available,
    output wire osd_chord
);
    // Pad: R L D U A B X Y L R Select Start, least-significant bit first.
    // Keypad: 0 1 2 3 4 5 6 7 8 9 * # . C End, LSB first.
    always @* begin
        joystick = 12'd0;
        owned = 12'hfff;
        keypad = 15'd0;
        keypad_available = 1'b0;
        case (controller_type)
            8'd1, 8'd4, 8'd6: begin // Coleco, Atari 7800, Atari 5200
                owned = 12'h03f;
                joystick[5] = buttons[0]; // B: first action
                joystick[4] = buttons[1]; // A: second action
                if (controller_type == 8'd6) begin
                    owned[11] = 1'b1;
                    joystick[11] = buttons[4]; // 5200 Start, not Pause/Reset
                end
                keypad_available = controller_type != 8'd4;
            end
            8'd34: begin // Coleco Super Action Controller
                owned = 12'h0ff;
                joystick[5] = buttons[0];
                joystick[4] = buttons[1];
                joystick[7] = buttons[2];
                joystick[6] = buttons[3];
                keypad_available = 1'b1;
            end
            8'd11: begin // Jaguar: A/B/C -> A/B/Y; Option/Pause -> Select/Start
                owned = 12'hcbf;
                joystick[4] = buttons[7];
                joystick[5] = buttons[1];
                joystick[7] = buttons[0];
                joystick[10] = buttons[4];
                joystick[11] = buttons[5];
                keypad_available = 1'b1;
            end
            8'd14: begin // Intellivision: three independent side buttons
                owned = 12'h0bf;
                joystick[5] = buttons[0];
                joystick[4] = buttons[1];
                joystick[7] = buttons[2];
                keypad_available = 1'b1;
            end
            8'd43: begin // Atari keypad has no directions or pad actions
                owned = 12'd0;
                keypad_available = 1'b1;
            end
            8'd47: begin // NTT: ordinary SNES controls plus fifteen keypad keys
                joystick[11:4] = {buttons[5], buttons[4], buttons[7], buttons[6],
                                   buttons[2], buttons[3], buttons[0], buttons[1]};
                keypad_available = 1'b1;
            end
            8'd3, 8'd8: begin // Preserve both legacy Saturn-style mappings
                joystick[11:4] = {buttons[5], buttons[6], buttons[9] | buttons[7],
                                   buttons[8], buttons[2], buttons[3], buttons[0], buttons[1]};
            end
            default: begin // Preserve ordinary SNES ID27 and other legacy pads
                joystick[11:4] = {buttons[5], buttons[4], buttons[7], buttons[6],
                                   buttons[2], buttons[3], buttons[0], buttons[1]};
            end
        endcase
        if (controller_type != 8'd43) joystick[3:0] = buttons[27:24];
        if (controller_type == 8'd6 || controller_type == 8'd14) begin
            // These types have X/Y but no documented POV. A residual HAT byte
            // must not introduce phantom or opposing directions.
            joystick[0] = analog[7:0] > 8'd200;
            joystick[1] = analog[7:0] < 8'd50;
            joystick[2] = analog[15:8] > 8'd200;
            joystick[3] = analog[15:8] < 8'd50;
        end
        if (keypad_available) begin
            keypad[11:0] = {buttons[19], buttons[17], buttons[16:8], buttons[18]};
            if (controller_type == 8'd47)
                keypad[14:12] = {buttons[23], buttons[21], buttons[20]};
        end
    end
    // Physical Down + Start + B. Missing buttons are not borrowed from USB for
    // this chord; profiles without Start cannot accidentally request the OSD.
    assign osd_chord = joystick[2] & joystick[11] & joystick[5];
endmodule
