// SPDX-License-Identifier: MIT
// Synthetic open-drain LLAPI peer using the documented 50 MHz wire timings.
// Drives only pins; never forces or assigns registers inside the host driver.
`timescale 1ns/1ps
module llapi_test_peer (
    input wire clk, host_latch, host_data,
    output reg release_latch = 1,
    output reg release_data = 1
);
    integer commands = 0;
    time last_poll_started = 0;
    integer reports = 0;
    task automatic cycles(input integer count);
        repeat (count) @(negedge clk);
    endtask

    task automatic command(input [7:0] expected);
        reg [7:0] observed;
        @(negedge host_latch);
        if (expected == 0) last_poll_started = $time;
        cycles(251);
        for (integer bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
            observed[bit_index] = !host_data;
            if (bit_index != 7) cycles(224);
        end
        if (observed !== expected)
            $fatal(1, "LLAPI command %02x, expected %02x", observed, expected);
        @(posedge host_latch);
        commands = commands + 1;
    endtask

    task automatic prepare_status;
        command(8'h00);
        cycles(152);
        release_latch = 0;
        release_data = 0;
        cycles(200);
        release_latch = 1;
        release_data = 1;
        command(8'h01);
        cycles(600);
    endtask

    task automatic status_bytes_with_leadin(input [103:0] payload, input integer count, input integer leadin);
        release_latch = 0;
        release_data = 1;
        cycles(leadin);
        for (integer byte_index = 0; byte_index < count; byte_index = byte_index + 1) begin
            for (integer bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                release_data = 1;
                cycles(109);
                release_data = !payload[byte_index*8 + bit_index];
                cycles(115);
            end
            release_data = 1;
            cycles(49);
            release_data = 0;
            cycles(50);
        end
        release_latch = 1;
        release_data = 1;
        if (count == 13) reports = reports + 1;
    endtask

    task automatic status_bytes(input [103:0] payload, input integer count);
        status_bytes_with_leadin(payload,count,100);
    endtask

    task automatic exchange(input [103:0] payload);
        prepare_status();
        status_bytes(payload, 13);
        cycles(800);
    endtask
endmodule
