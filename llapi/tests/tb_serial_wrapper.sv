// SPDX-License-Identifier: GPL-2.0-or-later
// Two real serial drivers and the actual SNES.sv controller/port instances,
// extracted verbatim by run_tests.py. No driver internals are forced.
`timescale 1ps/1ps
module tb_serial_wrapper;
    reg CLK_50M=0,clk_sys=0,RESET=1,OSD_STATUS=0;
    always #10000 CLK_50M=!CLK_50M;
    always #23285 clk_sys=!clk_sys; // independent ~21.477MHz core clock
    wire [6:0] USER_OUT,USER_IN;
    wire p0_latch,p0_data,p1_latch,p1_data;
    assign USER_IN=USER_OUT & {1'b1,p1_data,p1_latch,2'b11,p0_data,p0_latch};
    reg [12:0] joy_usb_0=13'h1fff,joy_usb_1=13'h15a5;
    reg [12:0] joy_usb_2=13'h1555,joy_usb_3=13'h0aaa,joy_usb_4=13'h1234;
    wire [12:0] joy0,joy1,joy2,joy3,joy4;
    reg [63:0] status=0;
    reg [1:0] mouse_mode=0;
    reg [24:0] ps2_mouse=0;
    reg JOY_STRB=0,JOY1_CLK=0,JOY2_CLK=0,JOY1_P6=1,JOY2_P6=1;
    wire [1:0] JOY1_DO_t,JOY2_DO;
    wire [15:0] joystick1_rumble;
    wire llapi_osd;
    snes_top_inputs dut(.vblank(1'b0),.piano(1'b0),.*);
    llapi_test_peer peer0(.clk(CLK_50M),.host_latch(USER_OUT[0]),.host_data(USER_OUT[1]),
        .release_latch(p0_latch),.release_data(p0_data));
    llapi_test_peer peer1(.clk(CLK_50M),.host_latch(USER_OUT[4]),.host_data(USER_OUT[5]),
        .release_latch(p1_latch),.release_data(p1_data));
    wire [28:0] sample0={dut.llapi_keypad_available[0],dut.llapi_keypad0,joy0};
    wire [28:0] sample1={dut.llapi_keypad_available[1],dut.llapi_keypad1,joy1};
    reg [28:0] previous0,previous1,next0,next1;
    reg pending0=0,pending1=0,monitor=0,allow_osd=0;
    integer atomic_checks=0,completed_reports=0,native_bits=0;
    reg watch_partial=0;
    reg [111:0] held_raw;
    always @(negedge CLK_50M)
        if(watch_partial && dut.llapi_bridge.port[1].report_valid && dut.llapi_bridge.port[1].report_update)
            $fatal(1,"Partial frame emitted a valid UPDATE");

    // Oracle enumerates only the USB functions absent from each physical pad.
    function automatic [12:0] wanted(input integer kind,input [11:0] value,input [12:0] usb);
        begin
            case(kind)
                0:wanted={usb[12],value}; // ordinary pad/Saturn/NTT
                1:wanted={usb[12:6],value[5:0]}; // Coleco/7800 two actions
                2:wanted={usb[12:8],value[7:0]}; // SAC four actions
                3:wanted={usb[12],value[11:10],usb[9:8],value[7],usb[6],value[5:0]}; // Jaguar
                4:wanted={usb[12],value[11],usb[10:6],value[5:0]}; // 5200
                5:wanted={usb[12:8],value[7],usb[6],value[5:0]}; // Intellivision
                default:wanted=usb; // keypad only, absent or invalid
            endcase
        end
    endfunction
    function automatic [103:0] frame(input [7:0] id,input [23:0] keys,
        input [7:0] x,input [7:0] y,input [7:0] hat);
        frame={hat,48'h808080808080,y,x,keys,id};
    endfunction
    always @(negedge clk_sys) begin
        if(monitor && !RESET && !OSD_STATUS) begin
            if(sample0 !== previous0 && sample0 !== {16'd0,joy_usb_0} && !(pending0 && sample0===next0))
                $fatal(1,"P1 mixed old/new type, pad, keypad or ownership: got%h old%h next%h",sample0,previous0,next0);
            if(sample1 !== previous1 && sample1 !== {16'd0,joy_usb_1} && !(pending1 && sample1===next1))
                $fatal(1,"P2 mixed old/new type, pad, keypad or ownership: got%h old%h next%h",sample1,previous1,next1);
            if(llapi_osd && !allow_osd) $fatal(1,"Unexpected OSD chord");
            if(joy2!==joy_usb_2 || joy3!==joy_usb_3 || joy4!==joy_usb_4)
                $fatal(1,"USB multitap players were displaced");
            atomic_checks=atomic_checks+2;
        end
    end
    task automatic ticks(input integer n);repeat(n)@(negedge CLK_50M);endtask
    task automatic core_ticks(input integer n);repeat(n)@(negedge clk_sys);endtask
    task automatic report0(input [103:0] payload,input integer kind,input [11:0] golden,
                           input bit available,input [14:0] keys);
        next0={available,keys,wanted(kind,golden,joy_usb_0)};pending0=1;
        peer0.exchange(payload);#1;
        if(sample0!==next0) $fatal(1,"P1 report %0d got%h wanted%h",payload[7:0],sample0,next0);
        if(payload[7:0]==0 || payload[7:0]==8'hf1 || payload[7:0]==8'hfe || payload[7:0]==8'hff) begin
            if(dut.llapi_bridge.port[0].report_valid)
                $fatal(1,"P1 accepted a rejected Enhanced1.2 identity");
        end else if(!dut.llapi_bridge.port[0].report_valid || dut.llapi_bridge.port[0].raw_type!==payload[7:0]
           || dut.llapi_bridge.port[0].raw_buttons[23:0]!==payload[31:8]
           || dut.llapi_bridge.port[0].raw_analog!==payload[103:32])
            $fatal(1,"P1 did not receive complete exact13-byte fixture");
        previous0=next0;pending0=0;completed_reports=completed_reports+1;
    endtask
    task automatic report1(input [103:0] payload,input integer kind,input [11:0] golden,
                           input bit available,input [14:0] keys);
        next1={available,keys,wanted(kind,golden,joy_usb_1)};pending1=1;
        peer1.exchange(payload);#1;
        if(sample1!==next1) $fatal(1,"P2 report %0d got%h wanted%h",payload[7:0],sample1,next1);
        if(payload[7:0]==0 || payload[7:0]==8'hf1 || payload[7:0]==8'hfe || payload[7:0]==8'hff) begin
            if(dut.llapi_bridge.port[1].report_valid)
                $fatal(1,"P2 accepted a rejected Enhanced1.2 identity");
        end else if(!dut.llapi_bridge.port[1].report_valid || dut.llapi_bridge.port[1].raw_type!==payload[7:0]
           || dut.llapi_bridge.port[1].raw_buttons[23:0]!==payload[31:8]
           || dut.llapi_bridge.port[1].raw_analog!==payload[103:32])
            $fatal(1,"P2 did not receive complete exact13-byte fixture");
        previous1=next1;pending1=0;completed_reports=completed_reports+1;
    endtask
    function automatic integer pad_target(input integer serial_bit);
        case(serial_bit)
            0:pad_target=5;1:pad_target=7;2:pad_target=10;3:pad_target=11;
            4:pad_target=3;5:pad_target=2;6:pad_target=1;7:pad_target=0;
            8:pad_target=4;9:pad_target=6;10:pad_target=8;11:pad_target=9;
            default:pad_target=-1;
        endcase
    endfunction
    function automatic bit pressed(input integer n,input [11:0] pad,input [14:0] keys,input bit ntt);
        begin
            pressed=0;
            if(n<12) pressed=pad[pad_target(n)];
            else if(ntt) begin
                if(n==13 || n>=32) pressed=1;
                else if(n>=16 && n<=29) pressed=keys[n-16];
                else if(n==31) pressed=keys[14];
            end else if(n>=16) pressed=1;
        end
    endfunction
    task automatic serial_probe;
        reg [28:0] a,b;
        bit ntt_a,ntt_b;
        a=status[7]?previous1:previous0;b=status[7]?previous0:previous1;
        ntt_a=status[54] && a[28];ntt_b=status[54] && b[28] && !status[17];
        JOY1_CLK=0;JOY2_CLK=0;JOY_STRB=1;core_ticks(4);JOY_STRB=0;core_ticks(4);
        for(integer i=0;i<40;i=i+1) begin
            if(JOY1_DO_t[0]!==!pressed(i,a[11:0],a[27:13],ntt_a)
               || JOY2_DO[0]!==!pressed(i,b[11:0],b[27:13],ntt_b))
                $fatal(1,"Top native serial bit%0d wrong: p1%b p2%b swap%b NTT%b",i,JOY1_DO_t,JOY2_DO,status[7],status[54]);
            native_bits=native_bits+2;
            JOY1_CLK=1;JOY2_CLK=1;core_ticks(3);JOY1_CLK=0;JOY2_CLK=0;core_ticks(3);
        end
    endtask
    initial begin
        previous0={16'd0,joy_usb_0};previous1={16'd0,joy_usb_1};next0=previous0;next1=previous1;
        ticks(8);
        if(sample0!==previous0 || sample1!==previous1 || USER_OUT[6:3]!==4'hf || USER_OUT[1:0]!==2'b11)
            $fatal(1,"Reset did not select USB/release pins");
        RESET=0;monitor=1;
        fork
            report0(frame(34,24'h00010f,128,128,1),2,12'h0f9,1,15'h0002);
            report1(frame(1,24'h080202,128,128,7),1,12'h01a,1,15'h0804);
        join
        serial_probe(); // default mode: gamepad only, numeric bits absent
        status[54]=1;serial_probe();status[7]=1;serial_probe();status[7]=0;
        fork
            report0(frame(47,24'h020005,128,128,3),0,12'h0a5,1,15'h0400);
            report1(frame(11,24'h0400b1,128,128,6),3,12'hc92,1,15'h0001);
        join
        serial_probe();
        fork
            report0(frame(14,24'h000404,20,240,2),5,12'h086,1,15'h0008);
            report1(frame(6,24'h080001,250,10,6),4,12'h029,1,15'h0800);
        join
        serial_probe();
        fork
            report0(frame(14,24'h000404,128,128,0),5,12'h080,1,15'h0008);
            report1(frame(6,24'h080011,128,128,2),4,12'h820,1,15'h0800);
        join
        serial_probe();
        fork
            report0(frame(43,24'h020021,0,255,4),6,0,1,15'h0400);
            report1(frame(4,24'h0ffff3,128,128,2),1,12'h031,0,0);
        join
        serial_probe();
        fork
            report0(frame(27,24'h0000c0,128,128,16),0,12'h300,0,0);
            report1(frame(20,24'h000101,128,128,255),0,12'h020,0,0);
        join
        serial_probe();
        fork
            report0(frame(255,24'hffffff,0,0,4),6,0,0,0);
            report1(frame(0,24'hffffff,0,0,4),6,0,0,0);
        join
        fork
            report0(frame(47,24'hffffff,128,128,8),0,12'hff0,1,15'h7fff);
            report1(frame(43,24'hffffff,0,0,4),6,0,1,15'h0fff);
        join
        serial_probe();status[7]=1;serial_probe();status[7]=0;
        // A disabled NTT setting retains all ordinary pad serial behavior.
        status[54]=0;serial_probe();status[54]=1;
        ticks(900000);
        if(sample0!=={16'd0,joy_usb_0} || sample1!=={16'd0,joy_usb_1} || llapi_osd)
            $fatal(1,"Disconnect timeout did not release all held pad/keypad inputs");
        previous0={16'd0,joy_usb_0};previous1={16'd0,joy_usb_1};serial_probe();
        fork
            report0(frame(0,0,128,128,8),6,0,0,0);
            report1(frame(47,24'h080001,128,128,8),0,12'h020,1,15'h0800);
        join
        // Enhanced1.2 holds the last coherent snapshot during a partial frame.
        // The receive watchdog must then release it without publishing any mixed data.
        pending1=1;next1={16'd0,joy_usb_1};
        held_raw={dut.llapi_bridge.port[1].raw_type,dut.llapi_bridge.port[1].raw_analog,dut.llapi_bridge.port[1].raw_buttons};
        watch_partial=1;
        peer1.prepare_status();peer1.status_bytes(frame(14,24'hffffff,0,0,8),2);ticks(800);
        if(sample1!==previous1 || !dut.llapi_bridge.port[1].report_valid
           || {dut.llapi_bridge.port[1].raw_type,dut.llapi_bridge.port[1].raw_analog,dut.llapi_bridge.port[1].raw_buttons}!==held_raw)
            $fatal(1,"Partial frame changed the last coherent NTT snapshot");
        ticks(60000);
        if(sample1!=={16'd0,joy_usb_1} || dut.llapi_bridge.port[1].report_valid)
            $fatal(1,"Partial report watchdog retained pad/keypad ownership");
        watch_partial=0;
        previous1=next1;pending1=0;
        allow_osd=1;report0(frame(47,24'h000021,128,128,4),0,12'h824,1,0);
        if(!llapi_osd) $fatal(1,"Valid physical OSD chord disappeared");
        OSD_STATUS=1;ticks(8);
        if(sample0!=={16'd0,joy_usb_0} || sample1!=={16'd0,joy_usb_1} || llapi_osd || USER_OUT!==7'h7f)
            $fatal(1,"OSD did not release both ports/pins");
        OSD_STATUS=0;allow_osd=0;previous0={16'd0,joy_usb_0};previous1={16'd0,joy_usb_1};
        fork
            report0(frame(43,24'h040000,0,0,0),6,0,1,15'h0001);
            report1(frame(34,0,128,128,8),2,0,1,0);
        join
        serial_probe();status[7]=1;serial_probe();
        // USB changes remain live while the physical report is unchanged.
        // Keypad-only P1 borrows every pad function; SAC P2 borrows only the
        // missing shoulders/menu buttons. SaveState bit12 can be released by
        // USB even while numeric LLAPI keys remain held.
        monitor=0;
        joy_usb_0=13'h0101;joy_usb_1=13'h1a00;ticks(8);
        previous0={1'b1,15'h0001,13'h0101};
        previous1={1'b1,15'd0,13'h1a00};
        if(sample0!==previous0 || sample1!==previous1 || llapi_osd)
            $fatal(1,"Live same-player USB complements or SaveState bit failed");
        monitor=1;serial_probe();
        $display("PASS serial wrapper: %0d reports, %0d atomic port checks, %0d native bits; USB/swap/8profiles/NTT/generic/abort/timeout/OSD",completed_reports,atomic_checks,native_bits);
        $finish;
    end
    initial begin #200000000000; $fatal(1,"Serial fixture timeout");end
endmodule
