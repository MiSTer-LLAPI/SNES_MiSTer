// SPDX-License-Identifier: MIT
`timescale 1ns/1ps
module tb_snapshot_cdc #(
    parameter integer WIDTH = 41,
    parameter integer DEST_HALF = 7
);
    reg src_clk=0, dst_clk=0, src_reset=1, dst_reset=1;
    reg dst_run=1, src_valid=0, src_update=0;
    reg [WIDTH-1:0] src_data=0;
    wire dst_valid, dst_update;
    wire [WIDTH-1:0] dst_data;
    always #10 src_clk = !src_clk;
    always #(DEST_HALF) if (dst_run) dst_clk = !dst_clk;
    llapi_snapshot_cdc #(.WIDTH(WIDTH)) dut(.*);
    integer updates=0, releases=0;
    reg after_disconnect=0, saw_release=0;
    reg [WIDTH-1:0] first_pattern, final_pattern;
    always @(negedge dst_clk) begin
        if (dst_update) begin
            updates=updates+1;
            if (!dst_valid) begin
                if (dst_data !== 0) $fatal(1,"Invalid mailbox data was nonzero");
                releases=releases+1;
                if (after_disconnect) saw_release=1;
            end else if (after_disconnect && dst_data === final_pattern && !saw_release)
                $fatal(1,"Reconnect overtook pending release");
        end
    end
    task automatic ticks(input integer n); repeat(n) @(negedge src_clk); endtask
    task automatic sample(input [WIDTH-1:0] value);
        src_data=value; src_valid=1; src_update=1; ticks(1); src_update=0;
    endtask
    initial begin
        first_pattern={WIDTH{1'b1}};
        final_pattern=first_pattern ^ ({{(WIDTH-1){1'b0}},1'b1} << (WIDTH-1));
        if (WIDTH==1) final_pattern=0;
        ticks(4); src_reset=0; dst_reset=0;
        sample(first_pattern); ticks(30);
        if (!dst_valid || dst_data !== first_pattern) $fatal(1,"Initial full-width capture failed");
        dst_run=0;
        sample(first_pattern);
        ticks(2); src_valid=0; ticks(1);
        after_disconnect=1;
        sample(final_pattern); ticks(20);
        dst_run=1; ticks(100);
        if (!dst_valid || dst_data !== final_pattern || !saw_release)
            $fatal(1,"Latest reconnect/clear barrier failed");
        src_reset=1;dst_reset=1;ticks(4);
        if (dst_valid || dst_data !== 0) $fatal(1,"Reset did not clear destination");
        $display("PASS mailbox width=%0d half=%0d updates=%0d releases=%0d",WIDTH,DEST_HALF,updates,releases);
        $finish;
    end
    initial begin #100000; $fatal(1,"Mailbox timeout"); end
endmodule
