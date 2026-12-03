// SPDX-License-Identifier: MIT
// Four-phase level-handshake mailbox with latest-sample coalescing. A loss of validity
// is delivered before a subsequent reconnect, even while a transfer is busy.
// Both reset inputs must assert together and release synchronously to their
// respective clocks. Physical bundled-data timing still requires STA review.
module llapi_snapshot_cdc #(
    parameter integer WIDTH = 41
) (
    input wire src_clk, src_reset,
    input wire src_valid, src_update,
    input wire [WIDTH-1:0] src_data,
    input wire dst_clk, dst_reset,
    output reg dst_valid,
    output reg dst_update,
    output reg [WIDTH-1:0] dst_data
);
    reg [WIDTH:0] holding;
    localparam IDLE = 2'd0, WAIT_CAPTURE = 2'd1, WAIT_RELEASE = 2'd2;
    reg [1:0] phase;
    reg request_level, captured_level;
    (* async_reg = "true" *) reg returned_meta, returned_sync;
    (* async_reg = "true" *) reg arrived_meta, arrived_sync;
    reg previously_valid;
    reg clear_queued, sample_queued;
    reg [WIDTH-1:0] newest;
    wire clear_event = previously_valid && !src_valid;
    wire sample_event = src_valid && (src_update || !previously_valid);

    always @(posedge src_clk or posedge src_reset) begin
        if (src_reset) begin
            holding <= 0;
            phase <= IDLE;
            request_level <= 0;
            returned_meta <= 0;
            returned_sync <= 0;
            previously_valid <= 0;
            clear_queued <= 0;
            sample_queued <= 0;
            newest <= 0;
        end else begin
            returned_meta <= captured_level;
            returned_sync <= returned_meta;
            previously_valid <= src_valid;
            if (sample_event) begin
                newest <= src_data;
                sample_queued <= 1;
            end
            if (!src_valid) sample_queued <= 0;
            if (clear_event) clear_queued <= 1;
            case (phase)
                IDLE: begin
                    if (clear_event || clear_queued) begin
                        holding <= 0;
                        clear_queued <= 0;
                        request_level <= 1;
                        phase <= WAIT_CAPTURE;
                    end else if (src_valid && (sample_event || sample_queued)) begin
                        holding <= {1'b1, sample_event ? src_data : newest};
                        sample_queued <= 0;
                        request_level <= 1;
                        phase <= WAIT_CAPTURE;
                    end
                end
                WAIT_CAPTURE: if (returned_sync) begin
                    request_level <= 0;
                    phase <= WAIT_RELEASE;
                end
                WAIT_RELEASE: if (!returned_sync) phase <= IDLE;
                default: begin
                    phase <= IDLE;
                    request_level <= 0;
                end
            endcase
        end
    end

    always @(posedge dst_clk or posedge dst_reset) begin
        if (dst_reset) begin
            arrived_meta <= 0;
            arrived_sync <= 0;
            captured_level <= 0;
            dst_data <= 0;
            dst_valid <= 0;
            dst_update <= 0;
        end else begin
            arrived_meta <= request_level;
            arrived_sync <= arrived_meta;
            dst_update <= 0;
            if (arrived_sync && !captured_level) begin
                {dst_valid, dst_data} <= holding;
                dst_update <= 1;
                captured_level <= 1;
            end
            if (!arrived_sync) captured_level <= 0;
        end
    end
endmodule
