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
    reg [7:0] bytes [0:34];
    reg [7:0] shift;
    integer fd, size, i, count=0, bits=0;
    always @(posedge sck) begin
        if (cs_n || !lcd_reset_n) $fatal(1,"SPI outside frame");
        shift={shift[6:0],mosi};
        bits=bits+1;
        if (bits==8) begin
            if (count>=35 || bytes[count]!==shift) $fatal(1,"byte %0d: got %h expected %h",count,shift,bytes[count]);
            case (count)
                0,1,3,5,6,7,12,17,22,27,32: if (dc!==0) $fatal(1,"command flagged data");
                default: if (dc!==1) $fatal(1,"data flagged command");
            endcase
            count=count+1;
            bits=0;
        end
    end
    initial begin
        #10000000;
        $fatal(1,"timeout PC=%h LED=%b bytes=%0d",cpu.pc[0],led,count);
    end
    initial begin
        {bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6]}=56'h113a5536002129;
        {bytes[7],bytes[8],bytes[9],bytes[10],bytes[11]}=40'h2a00ee00ef;
        {bytes[12],bytes[13],bytes[14],bytes[15],bytes[16]}=40'h2b00ef00ef;
        {bytes[17],bytes[18],bytes[19],bytes[20],bytes[21]}=40'h2cf81ff81f;
        {bytes[22],bytes[23],bytes[24],bytes[25],bytes[26]}=40'h2a00000000;
        {bytes[27],bytes[28],bytes[29],bytes[30],bytes[31]}=40'h2b00000000;
        {bytes[32],bytes[33],bytes[34]}=24'h2c07e0;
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
        if (count!=35 || led!==0 || !cs_n || pins[15]!==0) $fatal(1,"transfer incomplete %0d",count);
        $display("PASS xdstd -> PinBus -> ST7789: init, clipping, RGB565, ACK");
        $finish;
    end
endmodule
