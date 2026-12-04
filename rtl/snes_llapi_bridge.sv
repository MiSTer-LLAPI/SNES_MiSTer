// SPDX-License-Identifier: GPL-2.0-or-later
// Coherent pad, ownership, keypad and OSD state crosses as one per-port sample.
// USB composition is in the core clock domain, before the existing player swap.
module snes_llapi_bridge (
    input wire clk_50, clk_core,
    input wire reset, osd_open, vblank,
    input wire [6:0] user_in,
    output wire [6:0] user_out,
    input wire [12:0] usb0, usb1,
    output wire [12:0] joystick0, joystick1,
    output wire [14:0] keypad0, keypad1,
    output wire [1:0] keypad_available,
    output wire osd_chord
);
    wire common_reset = reset | osd_open;
    (* async_reg = "true" *) reg [1:0] source_reset = 2'b11;
    (* async_reg = "true" *) reg [1:0] core_reset = 2'b11;
    always @(posedge clk_50 or posedge common_reset)
        if (common_reset) source_reset <= 2'b11;
        else source_reset <= {source_reset[0], 1'b0};
    always @(posedge clk_core or posedge common_reset)
        if (common_reset) core_reset <= 2'b11;
        else core_reset <= {core_reset[0], 1'b0};

    wire [1:0] latch_out, data_out, core_valid, core_osd;
    wire [12:0] composed [0:1];
    wire [14:0] core_keypad [0:1];
    assign user_out = {1'b1, data_out[1], latch_out[1], 1'b1,
                       osd_open, data_out[0], latch_out[0]};
    assign joystick0 = composed[0];
    assign joystick1 = composed[1];
    assign keypad0 = core_keypad[0];
    assign keypad1 = core_keypad[1];
    assign osd_chord = |core_osd;

    genvar p;
    generate for (p = 0; p < 2; p = p + 1) begin : port
        wire [31:0] raw_buttons;
        wire [71:0] raw_analog;
        wire [7:0] raw_type;
        wire enabled, report_valid, report_update;
        // Preserve the SNES fork's policy: ID0 and searching ID255 are absent.
        wire accepted = report_valid && enabled && raw_type != 0 && raw_type != 8'hff;
        wire [11:0] mapped, mask;
        wire [14:0] mapped_keypad;
        wire mapped_osd, mapped_keypad_available;
        wire [40:0] core_sample;
        wire [12:0] usb = p == 0 ? usb0 : usb1;
        llapi_controller_port #(.EXTENDED_POLL_ACK(p == 0)) driver (
            .CLK_50M(clk_50), .ENABLE(!source_reset[1]), .LLAPI_SYNC(vblank),
            .IO_LATCH_IN(user_in[p*4]), .IO_LATCH_OUT(latch_out[p]),
            .IO_DATA_IN(user_in[p*4+1]), .IO_DATA_OUT(data_out[p]),
            .LLAPI_BUTTONS(raw_buttons), .LLAPI_ANALOG(raw_analog),
            .LLAPI_TYPE(raw_type), .LLAPI_EN(enabled), .LLAPI_MODES(),
            .LLAPI_VALID(report_valid), .LLAPI_UPDATE(report_update)
        );
        snes_llapi_profile profile (
            .controller_type(raw_type), .buttons(raw_buttons), .analog(raw_analog),
            .joystick(mapped), .owned(mask), .osd_chord(mapped_osd),
            .keypad(mapped_keypad), .keypad_available(mapped_keypad_available)
        );
        llapi_snapshot_cdc #(.WIDTH(41)) mailbox (
            .src_clk(clk_50), .src_reset(source_reset[1]),
            .src_valid(accepted), .src_update(report_update),
            .src_data({mapped_keypad_available, mapped_keypad, mapped_osd, mask, mapped}),
            .dst_clk(clk_core), .dst_reset(core_reset[1]),
            .dst_valid(core_valid[p]), .dst_update(), .dst_data(core_sample)
        );
        // The extra USB bit12 is the existing SaveState control, never LLAPI.
        assign composed[p] = core_valid[p]
            ? ((usb & ~{1'b0, core_sample[23:12]}) | {1'b0, core_sample[11:0]})
            : usb;
        assign core_osd[p] = core_valid[p] && core_sample[24];
        assign core_keypad[p] = core_valid[p] ? core_sample[39:25] : 15'd0;
        assign keypad_available[p] = core_valid[p] && core_sample[40];
    end endgenerate
endmodule
