`timescale 1ns/1ps
// Separate peripheral, common 25 MHz clock. PinBus P14..P31, ST7789 240x240.
module xd_display #(parameter MS=25000, X_OFFSET=0, Y_OFFSET=0)(
    input clk, reset_n, bus_init, bus_clk,
    inout [17:0] pins,
    output reg lcd_reset_n, sck, dc,
    output mosi, cs_n
);
    reg prev_clk, selected, addressed;
    reg [4:0] edge_no;
    reg [15:0] address;
    reg [9:0] identity;
    reg ack;
    assign pins[0] = bus_init ? identity[0] : 1'bz;
    assign pins[1] = bus_init ? 1'b1 : selected ? ack : 1'bz;
    assign pins[17:2] = bus_init ? 16'hffff : 16'hzzzz;
    wire [15:0] data = pins[17:2];
    always @(posedge clk) begin
        prev_clk <= bus_clk;
        if (!reset_n || bus_init) begin
            selected <= 0;
            edge_no <= 0;
            if (!reset_n) identity <= {8'hd1,2'b01};
            else if (prev_clk && !bus_clk) identity <= {1'b1,identity[9:1]};
        end else if (!prev_clk && bus_clk) begin
            if (edge_no==0) selected <= 0;
            address <= {pins[0],address[15:1]};
            edge_no <= edge_no + 1'b1;
        end else if (prev_clk && !bus_clk && edge_no==17) begin
            edge_no <= 0;
            selected <= address==16'hd001 && addressed;
        end
    end
    always @(posedge clk)
        if (!bus_init && !prev_clk && bus_clk && edge_no==0) addressed <= pins[0];

    localparam POWER=0, INIT=1, RECEIVE=2, WINDOW=3, PIXELS=4;
    reg [2:0] state, field;
    reg [3:0] index, bits;
    reg [23:0] delay_count;
    reg [7:0] shift;
    // Arguments 3 and 4 are dimensions for rectangles, endpoints for lines.
    reg [15:0] x,y,width,height,color;
    reg [7:0] last_x,last_y,col,row;
    reg line_cmd, diagonal, single_pixel;
    reg signed [10:0] dx, dy, err;
    wire [7:0] span_x = x < width ? width-x : x-width;
    wire [7:0] span_y = y < height ? height-y : y-height;
    wire signed [10:0] twice = err <<< 1;
    wire step_x = twice >= -dy;
    wire step_y = twice <= dx;
    assign mosi = shift[7];
    assign cs_n = bits==0;

    function [7:0] setup_byte;
        input [3:0] n;
        case(n)
            0: setup_byte=8'h11; // sleep out
            1: setup_byte=8'h3a;
            2: setup_byte=8'h55; // 16-bit pixel
            3: setup_byte=8'h36;
            4: setup_byte=0;
            5: setup_byte=8'h21;
            default: setup_byte=8'h29;
        endcase
    endfunction

    wire [15:0] x0=(diagonal ? col : x)+X_OFFSET, y0=(diagonal ? row : y)+Y_OFFSET;
    wire [15:0] x1=(diagonal ? col : last_x)+X_OFFSET, y1=(diagonal ? row : last_y)+Y_OFFSET;
    function [7:0] window_byte;
        input [3:0] n;
        case(n)
            0: window_byte=8'h2a;
            1: window_byte=x0[15:8];
            2: window_byte=x0[7:0];
            3: window_byte=x1[15:8];
            4: window_byte=x1[7:0];
            5: window_byte=8'h2b;
            6: window_byte=y0[15:8];
            7: window_byte=y0[7:0];
            8: window_byte=y1[15:8];
            9: window_byte=y1[7:0];
            default: window_byte=8'h2c;
        endcase
    endfunction

    reg finishing;
    always @(posedge clk) begin
        if (!reset_n) begin
            lcd_reset_n<=0;
            state<=POWER;
            delay_count<=MS*15;
            bits<=0;
            sck<=0;
            ack<=0;
            field<=0;
            finishing<=0;
            index<=0;
        end else if (bits!=0) begin
            sck<=!sck;
            if (sck) begin
                shift<={shift[6:0],1'b0};
                bits<=bits-1'b1;
            end
        end else if (delay_count!=0) delay_count<=delay_count-1'b1;
        else case(state)
            POWER: begin
                lcd_reset_n<=1;
                delay_count<=MS*150;
                state<=INIT;
            end
            INIT: begin
                shift<=setup_byte(index);
                dc<=index==2 || index==4;
                bits<=8;
                if (index==0) delay_count<=MS*120;
                index<=index+1'b1;
                if (index==6) begin
                    delay_count<=MS*20;
                    state<=RECEIVE;
                end
            end
            RECEIVE: begin
                if (finishing) begin ack<=1; finishing<=0; end
                else if (!pins[0]) ack<=0;
                else if (selected && !ack && !bus_clk && edge_no==0) begin
                    ack<=1;
                    field<=field+1'b1;
                    case (field)
                        0: begin
                            line_cmd<=data==4;
                            diagonal<=0; single_pixel<=data==2;
                            width<=1; height<=1;
                            if (data==1) begin
                                x<=0; y<=0; width<=240; height<=240; field<=5;
                            end else if (data!=2 && data!=3 && data!=4) field<=0;
                        end
                        1: x<=data;
                        2: begin y<=data; if (single_pixel) field<=5; end
                        3: width<=data;
                        4: height<=data;
                        5: begin
                            field<=0;
                            if (line_cmd && x<240 && y<240 && width<240 && height<240) begin
                                color<=data;
                                ack<=0; index<=0; state<=WINDOW;
                                if (x==width || y==height) begin
                                    // One contiguous window, even for reversed endpoints.
                                    x<=x<width ? x : width;
                                    y<=y<height ? y : height;
                                    col<=x<width ? x : width;
                                    row<=y<height ? y : height;
                                    last_x<=x<width ? width : x;
                                    last_y<=y<height ? height : y;
                                end else begin
                                    diagonal<=1;
                                    col<=x; row<=y;
                                    last_x<=width; last_y<=height;
                                    dx<={3'b0,span_x}; dy<={3'b0,span_y};
                                    err<={3'b0,span_x}-{3'b0,span_y};
                                end
                            end else if (!line_cmd && x<240 && y<240 && width!=0 && height!=0) begin
                                color<=data;
                                last_x<=width>=240-x ? 239 : x+width-1;
                                last_y<=height>=240-y ? 239 : y+height-1;
                                col<=x; row<=y;
                                ack<=0; index<=0; state<=WINDOW;
                            end
                        end
                    endcase
                end
            end
            WINDOW: begin
                bits<=8;
                shift<=window_byte(index);
                dc<=index!=0 && index!=5 && index!=10;
                index<=index+1'b1;
                if (index==10) begin index<=0; state<=PIXELS; end
            end
            PIXELS: begin
                dc<=1; bits<=8;
                shift<=index==0 ? color[15:8] : color[7:0];
                index<=index^1;
                if (index==1) begin
                    if (diagonal) begin
                        if (col==last_x && row==last_y) begin
                            state<=RECEIVE; finishing<=1;
                        end else begin
                            if (step_x) col<=col<last_x ? col+1'b1 : col-1'b1;
                            if (step_y) row<=row<last_y ? row+1'b1 : row-1'b1;
                            err<=err - (step_x ? dy : 11'sd0) + (step_y ? dx : 11'sd0);
                            state<=WINDOW;
                        end
                    end else if (col==last_x) begin
                        col<=x; row<=row+1'b1;
                        if (row==last_y) begin state<=RECEIVE; finishing<=1; end
                    end else col<=col+1'b1;
                end
            end
        endcase
    end
endmodule
