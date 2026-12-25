`timescale 1ns/1ps
module display_tb;
    reg clk=0, reset_n=0;
    always #20 clk=~clk;
    tri0 [31:0] pins;
    wire init, bus_clk, running, lcd_reset_n, sck, dc, mosi, cs_n;
    wire [3:0] led;
    wire [1:0] halted;
    xdcp16 #(.BUS_HALF(8)) cpu(clk,reset_n,1'b0,1'b1,pins,init,bus_clk,led,halted,running);
    xd_display #(.MS(4)) bridge(clk,reset_n,init,bus_clk,pins[31:14],lcd_reset_n,sck,dc,mosi,cs_n);
    reg [7:0] image [0:4095];
    reg [8:0] expected [0:255]; // DC and SPI byte
    reg [7:0] shift;
    integer fd, size, i, count=0, bits=0, total=0;
    task emit(input flag, input [7:0] value);
        begin
            expected[total]={flag,value};
            total=total+1;
        end
    endtask
    task window(input integer x0,y0,x1,y1, input [15:0] color);
        begin
            emit(0,'h2a); emit(1,0); emit(1,x0); emit(1,0); emit(1,x1);
            emit(0,'h2b); emit(1,0); emit(1,y0); emit(1,0); emit(1,y1);
            emit(0,'h2c);
            repeat ((x1-x0+1)*(y1-y0+1)) begin
                emit(1,color[15:8]); emit(1,color[7:0]);
            end
        end
    endtask
    always @(posedge sck) begin
        if (cs_n || !lcd_reset_n) $fatal(1,"SPI outside frame");
        shift={shift[6:0],mosi};
        bits=bits+1;
        if (bits==8) begin
            if (count>=total || expected[count]!=={dc,shift})
                $fatal(1,"byte %0d: got %h expected %h",count,{dc,shift},expected[count]);
            count=count+1;
            bits=0;
        end
    end
    initial begin
        #10000000;
        $fatal(1,"timeout PC=%h LED=%b bytes=%0d",cpu.pc[0],led,count);
    end
    initial begin
        emit(0,'h11); emit(0,'h3a); emit(1,'h55); emit(0,'h36);
        emit(1,0); emit(0,'h21); emit(0,'h29);
        window(238,239,239,239,'hf81f);
        window(0,0,0,0,'h07e0);
        window(128,7,132,7,'hffff);
        window(9,0,9,3,'h001f);
        window(4,1,4,1,'hf800);
        window(3,2,3,2,'hf800);
        window(2,2,2,2,'hf800);
        window(1,3,1,3,'hf800);
        window(0,4,0,4,'hffe0);
        window(1,3,1,3,'hffe0);
        window(1,2,1,2,'hffe0);
        window(2,1,2,1,'hffe0);
        window(2,0,2,0,'hffe0);
        // The rejected line must not write SPI bytes or consume the next command.
        window(239,239,239,239,'h1234);
        fd=$fopen("build/firmware.bin","rb");
        size=$fread(image,fd);
        $fclose(fd);
        repeat(5) @(negedge clk);
        reset_n=1;
        repeat(4) @(negedge clk);
        for (i=0;i<size/2;i=i+1) cpu.imem[i]={image[i*2+1],image[i*2]};
        cpu.boot.words=size/2;
        cpu.boot.started=1;
        wait(running && halted==3);
        if (count!=total || bits!=0 || led!==0 || !cs_n || pins[15]!==0) $fatal(1,"transfer incomplete %0d",count);
        $display("PASS xdstd -> PinBus -> ST7789: init, clipping, lines, RGB565, ACK");
        $finish;
    end
endmodule
