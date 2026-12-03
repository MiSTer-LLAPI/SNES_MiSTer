// SPDX-License-Identifier: GPL-2.0-or-later
// Exercise the real core serializer. The runner also compiles the baseline
// ioport under another module name for cycle-for-cycle compatibility checks.
`timescale 1ns/1ps
module tb_ioport_ntt;
    reg CLK=0;
    always #5 CLK=!CLK;
    reg MULTITAP=0,PORT_LATCH=0,PORT_CLK=0,PORT_P6=1,NTT_EN=0,MOUSE_EN=0;
    reg [11:0] JOYSTICK1=0,JOYSTICK2=0,JOYSTICK3=0,JOYSTICK4=0;
    reg [14:0] KEYPAD1=0;
    reg [24:0] MOUSE=0;
    wire [1:0] PORT_DO,baseline_do;
    wire [15:0] JOYSTICK1_RUMBLE,baseline_rumble;
    ioport dut(.*);
    ioport_baseline baseline(.CLK(CLK),.MULTITAP(MULTITAP),.PORT_LATCH(PORT_LATCH),
        .PORT_CLK(PORT_CLK),.PORT_P6(PORT_P6),.PORT_DO(baseline_do),
        .JOYSTICK1_RUMBLE(baseline_rumble),.JOYSTICK1(JOYSTICK1),.JOYSTICK2(JOYSTICK2),
        .JOYSTICK3(JOYSTICK3),.JOYSTICK4(JOYSTICK4),.MOUSE(MOUSE),.MOUSE_EN(MOUSE_EN));
    integer serial_checks=0,equivalence_checks=0;
    reg compare=0;
    always @(negedge CLK) if(compare && (!NTT_EN || MULTITAP || MOUSE_EN)) begin
        if(PORT_DO!==baseline_do || JOYSTICK1_RUMBLE!==baseline_rumble)
            $fatal(1,"Legacy pad/mouse/multitap/rumble diverged from baseline");
        equivalence_checks=equivalence_checks+1;
    end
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
    task automatic ticks(input integer n);repeat(n)@(negedge CLK);endtask
    task automatic latch;
        PORT_CLK=0;PORT_LATCH=1;ticks(4);PORT_LATCH=0;ticks(4);
    endtask
    task automatic read_stream(input [11:0] pad,input [14:0] keys,input bit ntt);
        for(integer b=0;b<40;b=b+1) begin
            if(PORT_DO[0]!==!pressed(b,pad,keys,ntt))
                $fatal(1,"Serial bit%0d got%b expected%b ntt%b pad%h keys%h",b,PORT_DO[0],!pressed(b,pad,keys,ntt),ntt,pad,keys);
            serial_checks=serial_checks+1;
            PORT_CLK=1;ticks(3);PORT_CLK=0;ticks(3);
        end
    endtask
    initial begin
        ticks(5);latch();compare=1;
        // Disabled mode must be an ordinary 16-bit pad even with every key held.
        KEYPAD1=15'h7fff;
        for(integer b=0;b<12;b=b+1) begin
            JOYSTICK1=1<<b;latch();read_stream(JOYSTICK1,KEYPAD1,0);
        end
        compare=0;NTT_EN=1;
        for(integer b=0;b<15;b=b+1) begin
            JOYSTICK1=12'h5a5;KEYPAD1=1<<b;latch();read_stream(JOYSTICK1,KEYPAD1,1);
        end
        KEYPAD1=15'h7fff;latch();read_stream(JOYSTICK1,KEYPAD1,1);
        // Inputs and mode are sampled by the latch; changes during a frame
        // must not splice two controller states into one serial response.
        JOYSTICK1=12'h81a;KEYPAD1=15'h4003;latch();
        JOYSTICK1=0;KEYPAD1=0;NTT_EN=0;read_stream(12'h81a,15'h4003,1);
        latch();read_stream(0,0,0);compare=1;
        // Multitap and mouse retain priority over the optional NTT extension.
        NTT_EN=1;MULTITAP=1;JOYSTICK1=12'h111;JOYSTICK2=12'h222;
        JOYSTICK3=12'h444;JOYSTICK4=12'h888;PORT_P6=1;
        latch();read_stream(JOYSTICK1,0,0);
        PORT_P6=0;ticks(4);read_stream(JOYSTICK3,0,0);
        MULTITAP=0;PORT_P6=1;MOUSE_EN=1;
        // Exercise real mouse accumulation, latch and its speed-cycle protocol.
        for(integer f=0;f<40;f=f+1) begin
            MOUSE=$random;MOUSE[24]=f[0];ticks(4);latch();
            for(integer b=0;b<36;b=b+1) begin PORT_CLK=1;ticks(3);PORT_CLK=0;ticks(3);end
            PORT_LATCH=1;ticks(3);PORT_CLK=1;ticks(3);PORT_CLK=0;PORT_LATCH=0;ticks(3);
        end
        // Disabled mode: randomized pad/multitap frames and rumble input bits.
        MOUSE_EN=0;NTT_EN=0;
        for(integer f=0;f<200;f=f+1) begin
            MULTITAP=f[0];PORT_P6=f[1];JOYSTICK1=$random;JOYSTICK2=$random;
            JOYSTICK3=$random;JOYSTICK4=$random;latch();
            for(integer b=0;b<40;b=b+1) begin
                PORT_P6=$random;PORT_CLK=1;ticks(3);PORT_CLK=0;ticks(3);
            end
        end
        $display("PASS native ioport: %0d serial bits, %0d baseline-equivalent cycles; 15 keys/signature/reserved/padding/latch/mouse/multitap/rumble",serial_checks,equivalence_checks);
        $finish;
    end
endmodule
