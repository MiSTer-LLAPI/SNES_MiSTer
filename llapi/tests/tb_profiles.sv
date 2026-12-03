// SPDX-License-Identifier: GPL-2.0-or-later
`timescale 1ns/1ps
module tb_profiles;
    reg [7:0] controller_type;
    reg [31:0] buttons;
    reg [71:0] analog;
    wire [11:0] joystick,owned;
    wire [14:0] keypad;
    wire keypad_available,osd_chord;
    snes_llapi_profile dut(.*);
    integer checks=0;
    integer ids[0:11];

    // Independent button-to-target table. Returns -1 for no pad function.
    function automatic integer target(input integer id,input integer raw);
        begin
            target=-1;
            if(raw>=24 && raw<=27 && id!=43 && id!=6 && id!=14) target=raw-24;
            else case(id)
                1,4,6: case(raw) 0:target=5;1:target=4;4:if(id==6)target=11;endcase
                34: case(raw) 0:target=5;1:target=4;2:target=7;3:target=6;endcase
                11: case(raw) 0:target=7;1:target=5;4:target=10;5:target=11;7:target=4;endcase
                14: case(raw) 0:target=5;1:target=4;2:target=7;endcase
                43: target=-1;
                3,8: case(raw) 0:target=5;1:target=4;2:target=7;3:target=6;
                     5:target=11;6:target=10;7,9:target=9;8:target=8;endcase
                default: case(raw) 0:target=5;1:target=4;2:target=7;3:target=6;
                         4:target=10;5:target=11;6:target=8;7:target=9;endcase
            endcase
        end
    endfunction
    function automatic integer key_target(input integer id,input integer raw);
        begin
            key_target=-1;
            if(id==1 || id==34 || id==11 || id==14 || id==6 || id==43 || id==47) begin
                if(raw>=8 && raw<=16) key_target=raw-7;
                if(raw==17) key_target=10;
                if(raw==18) key_target=0;
                if(raw==19) key_target=11;
                if(id==47) case(raw) 20:key_target=12;21:key_target=13;23:key_target=14;endcase
            end
        end
    endfunction
    function automatic [11:0] expected_mask(input integer id);
        reg [11:0] m;
        begin
            m=(id==6 || id==14)?12'h00f:12'd0;
            for(integer b=0;b<32;b=b+1) if(target(id,b)>=0) m[target(id,b)]=1;
            expected_mask=m;
        end
    endfunction
    task automatic check(input [11:0] pad,input [14:0] keys);
        begin
            #1;
            if(joystick!==pad || owned!==expected_mask(controller_type) || keypad!==keys)
                $fatal(1,"Profile %0d raw%h axes%h got pad%h mask%h keys%h wanted pad%h keys%h",
                       controller_type,buttons,analog,joystick,owned,keypad,pad,keys);
            if(keypad_available!==(key_target(controller_type,8)>=0))
                $fatal(1,"Wrong keypad availability for %0d",controller_type);
            if(|(joystick & ~owned)) $fatal(1,"Unowned pad function asserted");
            if(osd_chord!==(pad[2] && pad[5] && pad[11])) $fatal(1,"Wrong OSD semantics");
            checks=checks+1;
        end
    endtask
    reg [11:0] expected_pad;
    reg [14:0] expected_key;
    initial begin
        ids[0]=1;ids[1]=34;ids[2]=11;ids[3]=47;ids[4]=6;ids[5]=14;ids[6]=43;ids[7]=4;
        ids[8]=27;ids[9]=3;ids[10]=8;ids[11]=20;
        analog={9{8'd128}};
        for(integer i=0;i<12;i=i+1) begin
            controller_type=ids[i];buttons=0;check(0,0);
            for(integer b=0;b<32;b=b+1) begin
                buttons=32'b1<<b;expected_pad=0;expected_key=0;
                if(target(ids[i],b)>=0) expected_pad[target(ids[i],b)]=1;
                if(key_target(ids[i],b)>=0) expected_key[key_target(ids[i],b)]=1;
                check(expected_pad,expected_key);
            end
            // All keypad keys together cannot create a pad action or OSD chord.
            buttons=32'h00ffff00;expected_pad=0;expected_key=0;
            for(integer b=8;b<24;b=b+1) begin
                if(target(ids[i],b)>=0) expected_pad[target(ids[i],b)]=1;
                if(key_target(ids[i],b)>=0) expected_key[key_target(ids[i],b)]=1;
            end
            check(expected_pad,expected_key);
            // Both axes, every value, independent of all seven unused axes.
            for(integer axis=0;axis<2;axis=axis+1)
                for(integer value=0;value<256;value=value+1) begin
                    buttons=0;analog={9{8'd128}};analog[axis*8+:8]=value;
                    analog[71:16]=56'h0ff00ff00ff00f;expected_pad=0;
                    if(ids[i]==6 || ids[i]==14) begin
                        if(value<50) expected_pad[axis==0?1:3]=1;
                        if(value>200) expected_pad[axis==0?0:2]=1;
                    end
                    check(expected_pad,0);
                end
            analog={9{8'd128}};
        end
        // The FW3/4 table assigns no POV to types6/14. Prove that neutral axes
        // ignore residual HAT Up, and Left ignores a contradictory HAT Right.
        for(integer i=0;i<2;i=i+1) begin
            controller_type=i?14:6;buttons=1<<27;analog={9{8'd128}};
            analog[71:64]=0;check(0,0);
            buttons=1<<24;analog[71:64]=2;analog[7:0]=20;check(12'h002,0);
        end
        analog={9{8'd128}};
        controller_type=47;buttons=(1<<26)|(1<<5)|(1<<0);check(12'h824,0);
        controller_type=11;buttons=(1<<26)|(1<<5)|(1<<1);check(12'h824,0);
        controller_type=6;buttons=(1<<4)|(1<<0);analog[15:8]=240;check(12'h824,0);
        controller_type=43;buttons=32'hffffffff;analog=0;check(0,15'h0fff);
        $display("PASS profiles: %0d checks, 8 explicit types, legacy SNES/Saturn/generic, every raw bit/axis/key/chord",checks);
        $finish;
    end
endmodule
