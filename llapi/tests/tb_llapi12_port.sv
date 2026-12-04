// SPDX-License-Identifier: GPL-2.0-or-later
// Behavioral tests of the exact production Enhanced1.2 engine and adapter.
// Only open-drain wire pins are driven. No production register is forced.
`timescale 1ns/1ps
module tb_llapi12_port #(parameter bit EXTENDED_ACK=0);
    reg clk=0,enable=0;
    always #10 clk=~clk;
    wire host_latch,host_data,remote_latch,remote_data;
    wire valid,update,connected;
    wire [7:0] kind,modes;
    wire [31:0] buttons;
    wire [71:0] analog;
    llapi_controller_port #(.EXTENDED_POLL_ACK(EXTENDED_ACK)) dut (
        .CLK_50M(clk),.ENABLE(enable),.LLAPI_SYNC(1'b0),
        .IO_LATCH_IN(host_latch & remote_latch),.IO_LATCH_OUT(host_latch),
        .IO_DATA_IN(host_data & remote_data),.IO_DATA_OUT(host_data),
        .LLAPI_EN(connected),.LLAPI_TYPE(kind),.LLAPI_MODES(modes),
        .LLAPI_BUTTONS(buttons),.LLAPI_ANALOG(analog),
        .LLAPI_VALID(valid),.LLAPI_UPDATE(update)
    );
    llapi_test_peer peer(clk,host_latch,host_data,remote_latch,remote_data);
    integer checks=0,valid_updates=0;
    integer before_updates;
    time previous_done;
    reg [103:0] fixture;
    reg [31:0] last_buttons;
    reg [71:0] last_analog;
    reg [7:0] last_kind;
    always @(negedge clk) if (valid && update) valid_updates=valid_updates+1;
    task automatic ticks(input integer n);repeat(n)@(negedge clk);endtask
    task automatic check(input logic condition,input string description);
        checks=checks+1;
        if(condition!==1'b1)$fatal(1,"ACK%0d: %s kind=%h valid=%b buttons=%h",EXTENDED_ACK,description,kind,valid,buttons);
    endtask
    function automatic [103:0] frame(input [7:0] id,input [23:0] b,input [7:0] hat);
        frame={hat,64'h17365879aabbcdef,b,id};
    endfunction
    // Independent compass oracle, indexed only for valid whole-byte HATs.
    function automatic [3:0] directions(input [7:0] hat);
        case(hat)
            0:directions=4'b1000; 1:directions=4'b1001;
            2:directions=4'b0001; 3:directions=4'b0101;
            4:directions=4'b0100; 5:directions=4'b0110;
            6:directions=4'b0010; 7:directions=4'b1010;
            default:directions=0;
        endcase
    endfunction
    task automatic verify_report(input [103:0] value);
        check(valid && kind===value[7:0],"complete report owns the correct identity");
        check(buttons==={4'd0,directions(value[103:96]),value[31:8]},"all24buttons and strict HAT directions");
        check(analog===value[103:32],"all72raw analog/HAT bits survive unchanged");
        check(modes===0,"automatic mode/configuration commands stay disabled");
    endtask
    initial begin
        ticks(8);
        check(!valid && host_latch && host_data,"disabled engine releases pins and validity");
        enable=1;
        for(integer h=0;h<8;h=h+1)begin
            fixture=frame(11,24'ha53412,h);
            peer.exchange(fixture);verify_report(fixture);
        end
        fixture=frame(47,24'hfedcba,16);peer.exchange(fixture);verify_report(fixture);
        fixture=frame(34,24'h123456,255);peer.exchange(fixture);verify_report(fixture);
        previous_done=$time;
        peer.prepare_status();
        check(peer.last_poll_started-previous_done < 40000,"next poll begins promptly after the completed report");
        // Split high runs must not accumulate into a false receive-start.
        last_kind=kind;last_buttons=buttons;last_analog=analog;before_updates=valid_updates;
        peer.release_latch=0;peer.release_data=0;ticks(100);
        repeat(5)begin peer.release_data=1;ticks(4);peer.release_data=0;ticks(4);end
        ticks(200);
        check(valid_updates==before_updates && kind===last_kind && buttons===last_buttons && analog===last_analog,
            "nonconsecutive DATA highs cannot publish or mutate a frame");
        // A proper consecutive-high start after noise must still receive exact bytes.
        fixture=frame(6,24'h09ab87,7);
        peer.status_bytes_with_leadin(fixture,13,12);ticks(800);verify_report(fixture);
        check(valid_updates==before_updates+1,"exactly one coherent frame published after valid start");
        // A changed type byte without a complete payload must leave old data coherent.
        last_kind=kind;last_buttons=buttons;last_analog=analog;before_updates=valid_updates;
        peer.prepare_status();peer.status_bytes(frame(14,24'hffffff,0),2);ticks(100);
        check(valid && kind===last_kind && buttons===last_buttons && analog===last_analog && valid_updates==before_updates,
            "partial new identity never publishes mixed old/new data");
        ticks(60000);
        check(!valid && buttons===0,"receive watchdog releases stale inputs");
        fixture=frame(1,24'h000101,2);peer.exchange(fixture);verify_report(fixture);
        // ID0 is a rejected status in Enhanced1.2, even with pressed buttons.
        peer.exchange(frame(0,24'hffffff,0));check(!valid,"ID0 falls back instead of claiming input ownership");
        for(integer e=0;e<3;e=e+1)begin
            fixture=frame(4,24'h000003,1);peer.exchange(fixture);verify_report(fixture);
            peer.prepare_status();
            peer.status_bytes(frame(e==0?8'hf1:e==1?8'hfe:8'hff,24'hffffff,0),1);ticks(800);
            check(!valid && buttons===0,"protocol error status releases inputs");
        end
        // The first physical port permits an adapter's extended busy ACK.
        peer.command(8'h00);ticks(152);
        peer.release_latch=0;peer.release_data=0;ticks(400000);
        check(host_latch && host_data,"host leaves lines released during adapter busy ACK");
        peer.release_latch=1;peer.release_data=1;
        if(EXTENDED_ACK)begin
            peer.command(8'h01);ticks(600);
            fixture=frame(43,24'h080000,15);peer.status_bytes(fixture,13);ticks(800);verify_report(fixture);
        end else begin
            ticks(20);check(!valid,"bounded ACK on second port times out rather than staying valid");
            fixture=frame(43,24'h080000,15);peer.exchange(fixture);verify_report(fixture);
        end
        enable=0;ticks(5);
        check(!valid && host_latch && host_data,"disable clears a held report and releases both pins");
        enable=1;ticks(50);check(!valid,"reenable cannot replay a pre-disable report");
        fixture=frame(11,24'h000001,8);peer.exchange(fixture);verify_report(fixture);
        ticks(900000);check(!valid && buttons===0,"unanswered polling releases a held report");
        $display("PASS Enhanced1.2 actual wire port ACK%0d: %0d assertions; %0d valid snapshots; HAT/noise/repoll/errors/truncation/watchdog/recovery/disable",EXTENDED_ACK,checks,valid_updates);
        $finish;
    end
    initial begin #500000000;$fatal(1,"Enhanced1.2 wire test timeout");end
endmodule
