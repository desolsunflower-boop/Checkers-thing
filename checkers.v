module checkers (
    input wire clk_sys,          
    input wire rst,            
   
    // Buttons
    input wire btn_up,
    input wire btn_down,
    input wire btn_left,
    input wire btn_right,
    input wire btn_select,
    
    // VGA outputs
    output reg [3:0] vga_r,
    output reg [3:0] vga_g,
    output reg [3:0] vga_b,
    output wire      vga_hs,
    output wire      vga_vs
);

    // VGA clock (50MHz a 25MHz)
    reg clk_25mhz = 0;
    always @(posedge clk_sys or posedge rst) begin
        if (rst) clk_25mhz <= 0;
        else     clk_25mhz <= ~clk_25mhz;
    end

    // Board representation 8x8
    // 3'b000 = Blank, 3'b001 = Player, 3'b010 = Human's king, 3'b011 = AI, 3'b100 = AI's king
    reg [2:0] board [0:63];
    
    // Plane version of the board 64 squares * 3 bits = 192 bits
    wire [191:0] board_flattened;
    genvar g;
    generate
        for (g = 0; g < 64; g = g + 1) begin : flatten_board
            assign board_flattened[(g*3) +: 3] = board[g];
        end
    endgenerate
    //botones filtrados (sin rebotes)
    wire p_up, p_down, p_left; p_right, p_select;
    
    btn_debounce db_up (.clk(clk_25mhz), .rst(rst), .btn_in(btn_up),  .pulse_out(p_up))
                        btn_debounce db_down (.clk(clk_25mhz), .rst(rst), .btn_in(btn_down), .pulse_out(p_down))
                                              btn_debounce db_left (.clk(clk_25mhz), .rst(rst), btn_in(btn_left), .pulse_out(p_left))
    btn_debounce db_right (.clk(clk_25mhz), .rst(rst), btn_in(btn_right), .pulse_out(p_right))
    btn_debounce db_select (.clk(clk_25mhz), .rst(rst), btn_in(btn_select)); 
    reg [2:0] cursor_x; // 0- 7
    reg [2:0] cursor_y; // 0-7
    wire [5:0] cursor_index = {cursor_y, cursor_x}; // (cursor_y * 8) + cursor_x

    reg turno_actual; // 0 = Player, 1 = AI
    reg seleccionado = 0;
    reg [5:0] origen_sel;

    // Coordinates & signals for VGA
    wire [9:0] vga_x;
    wire [9:0] vga_y;
    wire       video_on;

    vga_controller vga_inst (
        .clk_25mhz (clk_25mhz),
        .rst       (rst),
        .x         (vga_x),
        .y         (vga_y),
        .hsync     (vga_hs),
        .vsync     (vga_vs),
        .video_on  (video_on)
    );

    // Pixels, on square = 32x32 pixels
    wire [4:0] grid_x = vga_x[9:5]; 
    wire [4:0] grid_y = vga_y[9:5]; 
    wire [4:0] local_x = vga_x[4:0];
    wire [4:0] local_y = vga_y[4:0];
    
    wire in_board = (grid_x < 5'd8) && (grid_y < 5'd8);
    wire [5:0] board_index = {grid_y[2:0], grid_x[2:0]};

    wire is_dark = ((grid_x[2:0] + grid_y[2:0]) % 2 == 1);
    wire is_highlighted = (grid_x[2:0] == cursor_x && grid_y[2:0] == cursor_y);

    wire [4:0] dx = (local_x > 16) ? (local_x - 16) : (16 - local_x);
    wire [4:0] dy = (local_y > 16) ? (local_y - 16) : (16 - local_y);
    wire is_circle = (dx + dy < 12);

    // AI signals
    wire [5:0] ia_origen;
    wire [5:0] ia_destino;
    wire       ia_listo;

    ia_minimax mi_ia (
        .clk        (clk_25mhz),
        .rst        (rst),
        .turno_ia   (turno_actual),
        .board_in   (board_flattened), // 192 bits
        .origen_out (ia_origen),       // 6 bits (0 a 63)
        .destino_out(ia_destino),      // 6 bits (0 a 63)
        .listo_out  (ia_listo)
    );

    // Combinational logic for player
    wire [2:0] orig_x = origen_sel[2:0];
    wire [2:0] orig_y = origen_sel[5:3];
    wire [2:0] dest_x = cursor_x;
    wire [2:0] dest_y = cursor_y;

    wire [2:0] delta_x = (orig_x > dest_x) ? (orig_x - dest_x) : (dest_x - orig_x);
    wire [2:0] delta_y = (orig_y > dest_y) ? (orig_y - dest_y) : (dest_y - orig_y);

    wire es_diagonal     = (delta_x == delta_y);
    wire es_paso_simple  = (delta_x == 3'd1);
    wire es_salto        = (delta_x == 3'd2);
    wire avanza_correcto = (board[origen_sel] == 3'b010) || (dest_y < orig_y);

    wire [2:0] mid_x     = (orig_x + dest_x) >> 1;
    wire [2:0] mid_y     = (orig_y + dest_y) >> 1;
    wire [5:0] mid_index = {mid_y, mid_x};

    // Sequential logic
    integer i, r, c;
    always @(posedge clk_25mhz or posedge rst) begin
        if (rst) begin
            cursor_x <= 3'd0;
            cursor_y <= 3'd7;
            turno_actual <= 1'b0; // Human Starts
            seleccionado <= 1'b0;

            for (i = 0; i < 64; i = i + 1) board[i] <= 3'b000;

            // Initial Pieces
            for (r = 0; r < 8; r = r + 1) begin
                for (c = 0; c < 8; c = c + 1) begin
                    if ((r + c) % 2 == 1) begin
                        if (r < 3)      board[{r[2:0], c[2:0]}] <= 3'b011; // AI
                        else if (r > 4) board[{r[2:0], c[2:0]}] <= 3'b001; // Human
                    end
                end
            end

        end else begin
            // Cursor movement via buttons
            if (btn_up && cursor_y > 0)       cursor_y <= cursor_y - 1;
            if (btn_down && cursor_y < 7)     cursor_y <= cursor_y + 1;
            if (btn_left && cursor_x > 0)     cursor_x <= cursor_x - 1;
            if (btn_right && cursor_x < 7)    cursor_x <= cursor_x + 1;

            // Players turn
            if (turno_actual == 1'b0) begin
                if (btn_select) begin
                    if (!seleccionado) begin
                        if (board[cursor_index] == 3'b001 || board[cursor_index] == 3'b010) begin
                            origen_sel   <= cursor_index;
                            seleccionado <= 1'b1;
                        end
                    end else begin
                        if ((board[cursor_index] == 3'b000) && es_diagonal && avanza_correcto) begin
                            
                            // Simple movement
                            if (es_paso_simple) begin
                                board[cursor_index] <= (dest_y == 3'd0) ? 3'b010 : board[origen_sel];
                                board[origen_sel]   <= 3'b000;
                                seleccionado        <= 1'b0;
                                turno_actual        <= 1'b1;
                            end
                            
                            // Jump Capture
                            else if (es_salto && (board[mid_index] == 3'b011 || board[mid_index] == 3'b100)) begin
                                board[cursor_index] <= (dest_y == 3'd0) ? 3'b010 : board[origen_sel];
                                board[origen_sel]   <= 3'b000;
                                board[mid_index]    <= 3'b000;
                                seleccionado        <= 1'b0;
                                turno_actual        <= 1'b1;
                            end else begin
                                seleccionado <= 1'b0;
                            end

                        end else begin
                            seleccionado <= 1'b0;
                        end
                    end
                end
            end

            // AI's turn
            else if (turno_actual == 1'b1) begin
                if (ia_listo) begin
                    board[ia_destino] <= (ia_destino[5:3] == 3'd7 && board[ia_origen] == 3'b011) ? 3'b100 : board[ia_origen];
                    board[ia_origen]  <= 3'b000;
                    
                    if ((ia_origen[5:3] > ia_destino[5:3] && (ia_origen[5:3] - ia_destino[5:3]) == 3'd2) ||
                        (ia_destino[5:3] > ia_origen[5:3] && (ia_destino[5:3] - ia_origen[5:3]) == 3'd2)) begin
                        board[{(ia_origen[5:3] + ia_destino[5:3]) >> 1, (ia_origen[2:0] + ia_destino[2:0]) >> 1}] <= 3'b000;
                    end

                    turno_actual <= 1'b0;
                end
            end
        end
    end

    // VGA combinational block
    always @(*) begin
        if (!video_on || !in_board) begin
            vga_r = 4'h0; vga_g = 4'h0; vga_b = 4'h0; // Fondo negro fuera del tablero
        end else begin
            // Background of the board
            if (is_dark) begin
                vga_r = 4'hB; vga_g = 4'hB; vga_b = 4'h6; // khaki 
            end else begin
                vga_r = 4'hF; vga_g = 4'hE; vga_b = 4'hC; // cream
            end

            // Highlighted cursor
            if (is_highlighted) begin
                vga_r = 4'h8; vga_g = 4'h0; vga_b = 4'h2; // burgundy
            end 
            // Pieces colors
            else if (is_dark && is_circle) begin
                case (board[board_index])
                    3'b001: begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hE; end // Player's pieces / Marfil white
                    3'b010: begin vga_r = 4'hE; vga_g = 4'hD; vga_b = 4'hB; end // Player's king / Champagne gold
                    3'b011: begin vga_r = 4'h5; vga_g = 4'h3; vga_b = 4'h1; end // AI's pieces / chocolate brown
                    3'b100: begin vga_r = 4'hD; vga_g = 4'h9; vga_b = 4'h8; end // AI´s king / Rose gold
                    default: ;
                endcase
            end
        end
    end

endmodule
