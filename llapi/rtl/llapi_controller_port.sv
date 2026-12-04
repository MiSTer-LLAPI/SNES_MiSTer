// SPDX-License-Identifier: GPL-2.0-or-later
// Controller-report adapter for the unchanged LLAPI Enhanced 1.2 engine.
// This layer preserves full raw reports and the cores' strict HAT convention.
module llapi_controller_port #(
    parameter bit EXTENDED_POLL_ACK = 0
) (
    input wire CLK_50M, ENABLE, IO_LATCH_IN, IO_DATA_IN, LLAPI_SYNC,
    output wire IO_LATCH_OUT, IO_DATA_OUT, LLAPI_EN,
    output wire [7:0] LLAPI_TYPE, LLAPI_MODES,
    output wire [31:0] LLAPI_BUTTONS,
    output wire [71:0] LLAPI_ANALOG,
    output wire LLAPI_VALID, LLAPI_UPDATE
);
    wire [31:0] raw_buttons;
    wire status_valid, status_update, link_fault;
    // Enhanced1.2's public snapshot is coherent. A link fault also invalidates
    // the consumer immediately; the existing mailbox transfers the release.
    assign LLAPI_VALID = status_valid && !link_fault;
    assign LLAPI_UPDATE = status_update || link_fault;
    // HAT0..7 are directions; every other FULL BYTE value is neutral.
    // Preserve all 24 controller buttons and all 72 analog/HAT bits unchanged.
    assign LLAPI_BUTTONS = {4'd0,
        (LLAPI_ANALOG[71:64] < 8 ? raw_buttons[27:24] : 4'd0),
        raw_buttons[23:0]};
    LLAPI_Enhanced #(
        .AUTO_MODES(0), .COMMAND_INTERFACE(0), .ALLOW_MODE_WRITES(0),
        .RAW_COMMANDS(0), .IMMEDIATE_REPOLL(1),
        .EXTENDED_POLL_ACK(EXTENDED_POLL_ACK)
    ) protocol (
        .CLK_50M(CLK_50M), .REPOLL_OFF(1'b0), .ENABLE(ENABLE),
        .IO_LATCH_IN(IO_LATCH_IN), .IO_LATCH_OUT(IO_LATCH_OUT),
        .IO_DATA_IN(IO_DATA_IN), .IO_DATA_OUT(IO_DATA_OUT),
        .LLAPI_SYNC(LLAPI_SYNC), .LLAPI_EN(LLAPI_EN), .LLAPI_TYPE(LLAPI_TYPE),
        .LLAPI_MODES(LLAPI_MODES), .LLAPI_BUTTONS(raw_buttons), .LLAPI_ANALOG(LLAPI_ANALOG),
        .CMD_VALID(1'b0), .CMD_OPCODE(8'd0), .CMD_PAYLOAD(16'd0),
        .CMD_RAW(1'b0), .CMD_TX_LENGTH(5'd0), .CMD_RX_LENGTH(4'd0), .CMD_TX_DATA(192'd0),
        .CMD_READY(), .CMD_DONE(), .CMD_ERROR(), .CMD_REPLY(), .CMD_REPLY_LENGTH(),
        .MODES_VALID(), .STATUS_VALID(status_valid), .STATUS_UPDATE(status_update),
        .LINK_FAULT(link_fault), .FAULT_REASON(), .TYPE_CHANGED(),
        .LAST_FAULT_REASON(), .poll_timing_us()
    );
endmodule
