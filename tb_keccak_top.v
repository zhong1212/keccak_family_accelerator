`timescale 1ns/1ps

module tb_keccak_top;

    // ========================================================================
    // 1. Khai báo tín hiệu kết nối DUT
    // ========================================================================
    reg         clk;
    reg         rst_n;
    reg  [3:0]  mode;
    reg         init;
    reg  [63:0] in_data;
    reg  [7:0]  in_keep;
    reg         in_valid;
    reg         in_last;
    wire        in_ready;
    wire [63:0] out_data;
    wire        out_valid;
    reg         out_ready;
    wire        done;

    integer err_cnt;
    integer test_cnt;
    integer mode_err;
    integer prev_err;
    integer i, k;

    // Bộ đếm chu kỳ thực nghiệm trong Testbench (Cách 1: không tốn tài nguyên RTL)
    reg [31:0] cycle_cnt;
    reg [31:0] xof_cyc;
    reg        counting;
    real       tp_50_mbps, tp_fmax_mbps;

    reg [63:0] squeeze_buf  [0:24];
    reg [63:0] shake128_exp [0:24];
    reg [63:0] shake256_exp [0:24];

    // ========================================================================
    // 2. Instantiate DUT (keccak_top)
    // ========================================================================
    keccak_top dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .mode      (mode),
        .init      (init),
        .in_data   (in_data),
        .in_keep   (in_keep),
        .in_valid  (in_valid),
        .in_last   (in_last),
        .in_ready  (in_ready),
        .out_data  (out_data),
        .out_valid (out_valid),
        .out_ready (out_ready),
        .done      (done)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk;

    // Bộ đếm chu kỳ thực nghiệm: reset khi init=1, dừng khi nhận xong word cuối
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cycle_cnt <= 32'd0;
            counting  <= 1'b0;
        end else if (init) begin
            cycle_cnt <= 32'd0;
            counting  <= 1'b1;
        end else if (counting) begin
            cycle_cnt <= cycle_cnt + 32'd1;
        end
    end

    // ========================================================================
    // 3. Các Task giao tiếp hệ thống & kiểm tra
    // ========================================================================
    task clear_inputs;
        begin
            init      = 1'b0;
            in_data   = 64'd0;
            in_keep   = 8'd0;
            in_valid  = 1'b0;
            in_last   = 1'b0;
            out_ready = 1'b0;
        end
    endtask

    task start_session;
        input [3:0] t_mode;
        begin
            mode = t_mode;
            @(negedge clk);
            init = 1'b1;
            @(posedge clk);
            #1;
            @(negedge clk);
            init = 1'b0;
            #1;
        end
    endtask

    // Gửi 1 word 64-bit theo chuẩn handshake in_valid && in_ready
    task send_word;
        input [63:0] data_w;
        input [7:0]  keep_w;
        input        last_w;
        input        stall_1_clk;
        begin
            if (stall_1_clk) begin
                @(negedge clk);
                in_valid = 1'b0;
                @(posedge clk);
                #1;
            end
            @(negedge clk);
            in_data  = data_w;
            in_keep  = keep_w;
            in_last  = last_w;
            in_valid = 1'b1;
            while (!in_ready) begin
                @(posedge clk);
                #1;
                @(negedge clk);
            end
            @(posedge clk);
            #1;
            @(negedge clk);
            in_valid = 1'b0;
            in_last  = 1'b0;
            in_keep  = 8'd0;
            in_data  = 64'd0;
        end
    endtask

    // Nhận N word 64-bit theo chuẩn handshake out_valid && out_ready
    task recv_words;
        input integer n_words;
        input         is_xof;
        input         with_backpressure;
        integer idx;
        begin
            for (idx = 0; idx < n_words; idx = idx + 1) begin
                // Chờ out_valid lên 1
                while (!out_valid) begin
                    @(posedge clk);
                    #1;
                end
                // Tùy chọn chèn 1 nhịp backpressure (out_ready = 0) để kiểm chứng giữ dữ liệu
                if (with_backpressure && (idx % 2 == 1)) begin
                    @(negedge clk);
                    out_ready = 1'b0;
                    @(posedge clk);
                    #1;
                end
                @(negedge clk);
                out_ready = 1'b1;
                #1;
                squeeze_buf[idx] = out_data;
                @(posedge clk);
                #1;
            end
            counting = 1'b0; // Chốt số chu kỳ ngay khi hoàn tất nhận word cuối
            @(negedge clk);
            out_ready = 1'b0;
            #1;

            if (!is_xof) begin
                if (done !== 1'b1 || out_valid !== 1'b0) begin
                    $display("[FAIL] @%0t ns | Hash xong khong bat done=1 / ha out_valid=0 (done=%b, out_valid=%b)", $time, done, out_valid);
                    err_cnt  = err_cnt + 1;
                    mode_err = mode_err + 1;
                end
            end else begin
                if (done !== 1'b0) begin
                    $display("[FAIL] @%0t ns | Che do XOF khong duoc tu bat done=1!", $time);
                    err_cnt  = err_cnt + 1;
                    mode_err = mode_err + 1;
                end
            end
        end
    endtask

    task check_digest;
        input integer       n_words;
        input               is_224;
        input [63:0]        e0, e1, e2, e3, e4, e5, e6, e7;
        input [8*40-1:0]    label;
        reg [63:0] exp_arr [0:7];
        integer w;
        begin
            exp_arr[0] = e0; exp_arr[1] = e1; exp_arr[2] = e2; exp_arr[3] = e3;
            exp_arr[4] = e4; exp_arr[5] = e5; exp_arr[6] = e6; exp_arr[7] = e7;
            for (w = 0; w < n_words; w = w + 1) begin
                if (is_224 && w == 3) begin
                    if (squeeze_buf[w][31:0] !== exp_arr[w][31:0]) begin
                        $display("[FAIL] %0s W3[31:0] | Got: %08h | Exp: %08h", label, squeeze_buf[w][31:0], exp_arr[w][31:0]);
                        err_cnt  = err_cnt + 1;
                        mode_err = mode_err + 1;
                    end
                end else begin
                    if (squeeze_buf[w] !== exp_arr[w]) begin
                        $display("[FAIL] %0s W%0d | Got: %016h | Exp: %016h", label, w, squeeze_buf[w], exp_arr[w]);
                        err_cnt  = err_cnt + 1;
                        mode_err = mode_err + 1;
                    end
                end
            end
        end
    endtask

    // Helper: tạo word 64-bit chứa chuỗi byte tăng dần bắt đầu từ base_byte
    function [63:0] make_seq_word;
        input integer base_byte;
        integer b;
        reg [7:0] bv;
        begin
            make_seq_word = 64'd0;
            for (b = 0; b < 8; b = b + 1) begin
                bv = (base_byte + b) & 8'hFF;
                make_seq_word[8*b +: 8] = bv;
            end
        end
    endfunction

    // ========================================================================
    // 4. Task chạy 5 kịch bản hệ thống cho 1 chế độ (5 x 10 = 50 testcases)
    // ========================================================================
    task run_5_system_tests;
        input [3:0]      t_mode;
        input [8*16-1:0] m_name;
        input [4:0]      t_rate;
        input integer    n_out;
        input            is_224;
        input            is_xof;
        // Expected "abc"
        input [63:0] a0, a1, a2, a3, a4, a5, a6, a7;
        // Expected ""
        input [63:0] z0, z1, z2, z3, z4, z5, z6, z7;
        // Expected "12345678"
        input [63:0] s0, s1, s2, s3, s4, s5, s6, s7;
        // Expected rate-boundary (t_rate words)
        input [63:0] r0, r1, r2, r3, r4, r5, r6, r7;
        // Expected 200-byte multi-block
        input [63:0] m0, m1, m2, m3, m4, m5, m6, m7;
        integer w;
        begin
            mode_err = 0;

            // --- CASE 1: "abc" (3 bytes) ---
            test_cnt = test_cnt + 1;
            prev_err = mode_err;
            start_session(t_mode);
            send_word(64'hDEAD_BEEF_AA63_6261, 8'b0000_0111, 1'b1, 1'b0);
            recv_words(n_out, is_xof, 1'b0);
            check_digest(n_out, is_224, a0, a1, a2, a3, a4, a5, a6, a7, "Case1('abc')");
            if (mode_err == prev_err) $display("[PASS] %0s - Case 1: 'abc' (3B) | Cycles: %0d", m_name, cycle_cnt);

            // --- CASE 2: "" (0 bytes) ---
            test_cnt = test_cnt + 1;
            prev_err = mode_err;
            start_session(t_mode);
            send_word(64'hFFFF_FFFF_FFFF_FFFF, 8'h00, 1'b1, 1'b0);
            recv_words(n_out, is_xof, 1'b0);
            check_digest(n_out, is_224, z0, z1, z2, z3, z4, z5, z6, z7, "Case2(Empty)");
            if (mode_err == prev_err) $display("[PASS] %0s - Case 2: Empty (0B) | Cycles: %0d", m_name, cycle_cnt);

            // --- CASE 3: "12345678" (8 bytes, kích hoạt S_PAD_EXTRA) ---
            test_cnt = test_cnt + 1;
            prev_err = mode_err;
            start_session(t_mode);
            send_word(64'h3837_3635_3433_3231, 8'hFF, 1'b1, 1'b0);
            recv_words(n_out, is_xof, 1'b0);
            check_digest(n_out, is_224, s0, s1, s2, s3, s4, s5, s6, s7, "Case3('12345678')");
            if (mode_err == prev_err) $display("[PASS] %0s - Case 3: '12345678' (8B S_PAD_EXTRA) | Cycles: %0d", m_name, cycle_cnt);

            // --- CASE 4: Tràn đúng ranh giới Rate (t_rate * 8 bytes) ---
            test_cnt = test_cnt + 1;
            prev_err = mode_err;
            start_session(t_mode);
            for (w = 0; w < t_rate; w = w + 1) begin
                send_word(make_seq_word(w * 8), 8'hFF, (w == t_rate - 1) ? 1'b1 : 1'b0, 1'b0);
            end
            recv_words(n_out, is_xof, 1'b0);
            check_digest(n_out, is_224, r0, r1, r2, r3, r4, r5, r6, r7, "Case4(Rate-Boundary)");
            if (mode_err == prev_err) $display("[PASS] %0s - Case 4: Rate-Boundary (%0dB) | Cycles: %0d", m_name, t_rate * 8, cycle_cnt);

            // --- CASE 5: Đa block (200 bytes = 25 words) + Backpressure 2 đầu ---
            test_cnt = test_cnt + 1;
            prev_err = mode_err;
            start_session(t_mode);
            for (w = 0; w < 25; w = w + 1) begin
                send_word(make_seq_word(w * 8), 8'hFF, (w == 24) ? 1'b1 : 1'b0, (w % 5 == 2));
            end
            recv_words(n_out, is_xof, 1'b1);
            check_digest(n_out, is_224, m0, m1, m2, m3, m4, m5, m6, m7, "Case5(200B+BP)");
            tp_50_mbps   = (1600.0 * 50.0)   / cycle_cnt;
            tp_fmax_mbps = (1600.0 * 137.21) / cycle_cnt;
            if (mode_err == prev_err) $display("[PASS] %0s - Case 5: Multi-Block 200B + BP | Cycles: %0d | TP@50MHz: %0.2f Mbps | TP@137.21MHz: %0.2f Mbps", m_name, cycle_cnt, tp_50_mbps, tp_fmax_mbps);
        end
    endtask

    // ========================================================================
    // 5. Task kiểm thử XOF dài nhiều block (200B = 25 words) & ngắt init
    // ========================================================================
    task run_long_xof_test;
        input [3:0]      t_mode;
        input [8*16-1:0] m_name;
        input            use_128;
        integer w;
        begin
            test_cnt = test_cnt + 1;
            mode_err = 0;

            start_session(t_mode);
            send_word(64'h0000_0000_0063_6261, 8'b0000_0111, 1'b1, 1'b0);
            recv_words(25, 1'b1, 1'b1); // Đọc 25 words > 1 block Rate
            xof_cyc = cycle_cnt;

            for (w = 0; w < 25; w = w + 1) begin
                if (use_128) begin
                    if (squeeze_buf[w] !== shake128_exp[w]) begin
                        $display("[FAIL] %0s Long-XOF W%0d | Got: %016h | Exp: %016h", m_name, w, squeeze_buf[w], shake128_exp[w]);
                        err_cnt  = err_cnt + 1;
                        mode_err = mode_err + 1;
                    end
                end else begin
                    if (squeeze_buf[w] !== shake256_exp[w]) begin
                        $display("[FAIL] %0s Long-XOF W%0d | Got: %016h | Exp: %016h", m_name, w, squeeze_buf[w], shake256_exp[w]);
                        err_cnt  = err_cnt + 1;
                        mode_err = mode_err + 1;
                    end
                end
            end

            // Ngắt giữa phiên XOF bằng init = 1 và băm lại SHA3-256("abc")
            start_session(4'd5);
            if (in_ready !== 1'b1 || out_valid !== 1'b0) begin
                $display("[FAIL] %0s init sau XOF khong reset ve S_ABSORB!", m_name);
                err_cnt  = err_cnt + 1;
                mode_err = mode_err + 1;
            end
            send_word(64'h0000_0000_0063_6261, 8'b0000_0111, 1'b1, 1'b0);
            recv_words(4, 1'b0, 1'b0);
            check_digest(4, 1'b0,
                64'hb225e24fa75d983a, 64'hbd90d36b2d175c04,
                64'h5b529d3e6e085f85, 64'h3215431145e2bf46,
                64'd0, 64'd0, 64'd0, 64'd0,
                "Post-XOF SHA3-256('abc')");

            if (mode_err == 0) $display("[PASS] %0s - Long XOF (200B Multi-Squeeze) & Sync init recovery | XOF-200B Cycles: %0d | Post-XOF Cycles: %0d", m_name, xof_cyc, cycle_cnt);
        end
    endtask

    // ========================================================================
    // 6. Thực thi toàn bộ 52 Testcases hệ thống
    // ========================================================================
    initial begin
        err_cnt  = 0;
        test_cnt = 0;
        mode_err = 0;
        rst_n    = 1'b0;
        mode     = 4'd0;
        clear_inputs();

        // Nạp vector chuẩn 200B cho SHAKE-128 & SHAKE-256 ("abc")
        shake128_exp[ 0] = 64'h5cbf18d82d098158; shake128_exp[ 1] = 64'ha7cbfb93b7dda3f8;
        shake128_exp[ 2] = 64'h5fd3a626c5d59740; shake128_exp[ 3] = 64'hc82c0f945133b897;
        shake128_exp[ 4] = 64'h2c3fcd2af30ac544; shake128_exp[ 5] = 64'h9b506f70686506dd;
        shake128_exp[ 6] = 64'h3fae5d2958debdc1; shake128_exp[ 7] = 64'h788357ca0f9a1a89;
        shake128_exp[ 8] = 64'h61ce141261f8419a; shake128_exp[ 9] = 64'ha2d1626a28df9423;
        shake128_exp[10] = 64'h9538c5b94da92a25; shake128_exp[11] = 64'h32f2d4bec27d716c;
        shake128_exp[12] = 64'ha10a737c854c29a0; shake128_exp[13] = 64'h1f20f16210ac6760;
        shake128_exp[14] = 64'hc6e4cdb9cf77d3b0; shake128_exp[15] = 64'ha4bb62347fb29935;
        shake128_exp[16] = 64'hf79f1f806c29eda0; shake128_exp[17] = 64'h14ee7630bb0273f5;
        shake128_exp[18] = 64'hab768ee62aa3975f; shake128_exp[19] = 64'h9ad45b67518dc466;
        shake128_exp[20] = 64'h4e5847562f0829cc; shake128_exp[21] = 64'h8057f05a3f1ba06a;
        shake128_exp[22] = 64'h26b2b8ecf83f975f; shake128_exp[23] = 64'hcd1f1cf0a6ad32ac;
        shake128_exp[24] = 64'hcdb4a56a00cb1848;

        shake256_exp[ 0] = 64'h77a8601360663348; shake256_exp[ 1] = 64'h4d11c40c0863681c;
        shake256_exp[ 2] = 64'heee1f1f83045b48d; shake256_exp[ 3] = 64'h39578be737ea944f;
        shake256_exp[ 4] = 64'h86536a18ef5ba1d5; shake256_exp[ 5] = 64'haa1f7e52c04457c7;
        shake256_exp[ 6] = 64'h4f2aa162e426879f; shake256_exp[ 7] = 64'he451e70188bd06eb;
        shake256_exp[ 8] = 64'h9729f30412148513; shake256_exp[ 9] = 64'h7765c5137a04d39f;
        shake256_exp[10] = 64'h7b1570244da6ad24; shake256_exp[11] = 64'h784d94208628dc3c;
        shake256_exp[12] = 64'h093f9912d9dbcddb; shake256_exp[13] = 64'h3151e92cfb64f113;
        shake256_exp[14] = 64'hfccb516d3e9ad0a2; shake256_exp[15] = 64'h34635ca7d7202762;
        shake256_exp[16] = 64'h29cca771ecd7a2e8; shake256_exp[17] = 64'h581affee10a60ecf;
        shake256_exp[18] = 64'h99a7fa0030a59082; shake256_exp[19] = 64'hb3d03cbdc0cebe32;
        shake256_exp[20] = 64'hda1aed7f395d7e3a; shake256_exp[21] = 64'hfddcf40399b94294;
        shake256_exp[22] = 64'h0ff4fa5039ed5985; shake256_exp[23] = 64'h673bed10d7b5f3e6;
        shake256_exp[24] = 64'h19e1bff61a771375;

        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        // Mode 0: Keccak-224 (rate=18w, out=28B)
        run_5_system_tests(4'd0, "Keccak-224", 5'd18, 4, 1'b1, 1'b0,
            64'he1eb0685761104c3, 64'h387de8e21e1b87c2, 64'h979b0a30172334df, 64'h00000000a8c65ea9, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h08e1a82b503718f7, 64'h55b8ad65d3d8bd37, 64'h482b55fc02568991, 64'h00000000bd0a39b7, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h1a8c743189a47dec, 64'he3ab05cd412a200d, 64'h0fae565d54bdce45, 64'h00000000ba3f468c, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h14bd4e157e3971d2, 64'h0d4fb0e570c68905, 64'h364853db60c687c2, 64'h000000002535c083, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h5abbf65b15a62219, 64'h25917197c90051de, 64'h5d7d3473825de496, 64'h00000000c9f3a1ac, 64'd0, 64'd0, 64'd0, 64'd0);

        // Mode 1: Keccak-256 (rate=17w, out=32B)
        run_5_system_tests(4'd1, "Keccak-256", 5'd17, 4, 1'b0, 1'b0,
            64'h4fa945ea7a65034e, 64'h67d6c826a87bd4c7, 64'h36a0643ae3e6d1c0, 64'h456c2da18ff544ec, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h3c23f7860146d2c5, 64'hc003c7dcb27d7e92, 64'h3b2782ca53b600e5, 64'h70a4855d04d8fa7b, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h0936c27baa4f22a9, 64'h1b3a01cee753611f, 64'hdfcea7182c802c0a, 64'h32903517218f70eb, 64'd0, 64'd0, 64'd0, 64'd0,
            64'he49c7fabf159e77c, 64'h660a6bc270997137, 64'hf87de1383efe11ff, 64'h7e807f7d9cd2f59c, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h79793e8697aab0bf, 64'h0b887ebb337ccf43, 64'h92c003273d3f54b4, 64'h90b857afc201693c, 64'd0, 64'd0, 64'd0, 64'd0);

        // Mode 2: Keccak-384 (rate=13w, out=48B)
        run_5_system_tests(4'd2, "Keccak-384", 5'd13, 6, 1'b0, 1'b0,
            64'h7b3333f06511dff7, 64'h2f6aad88d2e798e0, 64'h369cb4607a9d4074, 64'h991f1b16de182264, 64'ha331afafe481c6f8, 64'h8ec2e363b79fb24d, 64'd0, 64'd0,
            64'hcf9aa2636a14232c, 64'haa4ec2f8883be799, 64'hcc0c7871a70ac67d, 64'h9b47e28ffafb6a00, 64'h4174336213b2d22d, 64'hff57199115b512ac, 64'd0, 64'd0,
            64'h2e19f6815aac5499, 64'h46ce0c79bf917ba0, 64'h983b3a5f8096bbb3, 64'hc6c828fc68598526, 64'h62fa937506c2dfbb, 64'hbb7a13aa2027f777, 64'd0, 64'd0,
            64'h1130fc3444e46d7f, 64'h01e8816e18347c50, 64'h673ec6f45220f874, 64'h5976ec3528c85fb8, 64'h35985684240567a7, 64'h3f5e782cc8cd8bc9, 64'd0, 64'd0,
            64'he7730533130ab0bd, 64'hcab64344c6be5256, 64'h93167efb87b41295, 64'h98ff685dd5040d54, 64'hbcbb53bd0ad35cb2, 64'h9d475c19121cba27, 64'd0, 64'd0);

        // Mode 3: Keccak-512 (rate=9w, out=64B)
        run_5_system_tests(4'd3, "Keccak-512", 5'd9, 8, 1'b0, 1'b0,
            64'h9a6b10eac27d5818, 64'h1c4212332be36315, 64'h22c97bf0f1c764a1, 64'he5a1a3ce773dc8a9, 64'h372590731099c6d0, 64'h37292664c94ac12d, 64'h9db1652a7ec14095, 64'h96bb009d1a51aa77,
            64'h92eb3c4cde42ab0e, 64'hb246e7ffac91fc35, 64'h0ec6b766c3a8299c, 64'h04436af366c4674e, 64'h7679d8f9caa90fc0, 64'hb41367e0cb9b46ba, 64'h16fb6927ef91f035, 64'h0e6870363db3da0c,
            64'h6753c3b3d4d78a22, 64'h679ccfb75ccf342f, 64'h51360c36a1c9ef36, 64'h0683ccfb07b91969, 64'he5191852b17be248, 64'hdbdfaf7883623547, 64'hecaf786609e9204e, 64'hd2e4c0b29927ec90,
            64'h534085903623fa76, 64'h1134f331286afe45, 64'h10e25610116bee3b, 64'hb41a7c6ef52a0872, 64'he0885fdbdb588845, 64'hc9104365ca386dd8, 64'h974f1f9c311207a3, 64'h279546c03a9ffe83,
            64'hf861b9621bd852f4, 64'h3780e7cb28823f02, 64'he029efdc9dc4369b, 64'h53ccc230a901fbdf, 64'h24d2f0e36aed94a6, 64'h84814a8155bef1a2, 64'h8aa4f4cd6bd5901b, 64'hfc14dc328a253f63);

        // Mode 4: SHA3-224 (rate=18w, out=28B)
        run_5_system_tests(4'd4, "SHA3-224", 5'd18, 4, 1'b1, 1'b0,
            64'h4af28c3f4c8242e6, 64'h6f763c7dee3492d0, 64'had940c8d16a5a3c9, 64'h00000000df6fb473, 64'd0, 64'd0, 64'd0, 64'd0,
            64'hb7db673642034e6b, 64'habb10e4f45156e3b, 64'h3f8e071b9a7f59d4, 64'h00000000c76b5a5b, 64'd0, 64'd0, 64'd0, 64'd0,
            64'hbb637a8a8677f964, 64'h0ab587c510cddd65, 64'h997c66fe85e81fd2, 64'h00000000f1d6c5ac, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h1399f1086a5ee75b, 64'h55c46c056c03d8a1, 64'h2a3fcaae90dc986b, 64'h00000000dcde6406, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h499537c5db90cd8b, 64'h12ae24be1f8ae7b5, 64'h61047517efca920d, 64'h00000000971e2b26, 64'd0, 64'd0, 64'd0, 64'd0);

        // Mode 5: SHA3-256 (rate=17w, out=32B)
        run_5_system_tests(4'd5, "SHA3-256", 5'd17, 4, 1'b0, 1'b0,
            64'hb225e24fa75d983a, 64'hbd90d36b2d175c04, 64'h5b529d3e6e085f85, 64'h3215431145e2bf46, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h66d71ebff8c6ffa7, 64'h62d661a05647c151, 64'hfa493be44dff80f5, 64'h4a43f8804b0ad882, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h75da9f4f1fdad139, 64'h49216cb7290b2cac, 64'h35ce40326e2557fe, 64'h2282896d6b4de7e1, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h91a28024f9cf3ccf, 64'he130c41783d3c260, 64'h69108817eebf4947, 64'he530498c3fe7df57, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h8ce45ebf638f725f, 64'hfa980349c053f477, 64'h9abe564e4c8d5b64, 64'h99a86c4d34eccf41, 64'd0, 64'd0, 64'd0, 64'd0);

        // Mode 6: SHA3-384 (rate=13w, out=48B)
        run_5_system_tests(4'd6, "SHA3-384", 5'd13, 6, 1'b0, 1'b0,
            64'hc96f5188824901ec, 64'h8dadc6e2589f4526, 64'h258cc00fcb73b4f9, 64'hb2e49be4f07cda96, 64'hf5c77a92ea8cd898, 64'h256d3728f2edf139, 64'd0, 64'd0,
            64'h7d4f5e845ba7630c, 64'h85244c2e857d1001, 64'h61fc94aaaa501ac5, 64'h2a3a98eebb715e99, 64'h47db4a26313871c3, 64'h04f0d558e0d16bfb, 64'd0, 64'd0,
            64'h9978a9234a284491, 64'h4c1b6c4f1f1a03c1, 64'h87cf5c01ef56b186, 64'hdf64c39644a5c204, 64'h357c615027c09fab, 64'h4e5b030cb65ca24a, 64'd0, 64'd0,
            64'he51bb4f85c0d8d5b, 64'hc3babdfccb8fbe07, 64'hd6fe30d468b38ea2, 64'ha48d3aa978aa0a78, 64'h44a39c948504c5a6, 64'ha30560a991be28f2, 64'd0, 64'd0,
            64'h7c4ac5b3b1eb3fb1, 64'h1f1d3a697f36696b, 64'h3ff2de6d9b704531, 64'h9cfba13e137458f1, 64'ha99aecf47fee48fa, 64'hf7cd3ce341a6de87, 64'd0, 64'd0);

        // Mode 7: SHA3-512 (rate=9w, out=64B)
        run_5_system_tests(4'd7, "SHA3-512", 5'd9, 8, 1'b0, 1'b0,
            64'h8a16571a0b8551b7, 64'h6e096b4b92cd9356, 64'h0df744748221f608, 64'h2e71d240025d4f88, 64'hc9f32a19e916e110, 64'h4093e34776c57e1a, 64'ha5d508f44c0b3457, 64'hf053ec4e27f89265,
            64'hc59a3aa2cc739fa6, 64'h6e755a18dc67b5c8, 64'h5958e24f1682c997, 64'ha6805c47c1dcd1e0, 64'h4cf9f5f13a12b215, 64'h58c53a2c40e9e311, 64'he3d3b6959d1900f5, 64'h26cd1d2886857501,
            64'h664c3769c8ba568a, 64'h7a96f06f62a14394, 64'hb5f6fa833f1258f2, 64'h90bd6b1e54dd315e, 64'hbf94327185338a30, 64'hfef8f88cbc61882e, 64'h81d519dbc4f941da, 64'h7098ac5ee85d6b1a,
            64'h83a971e9bbf2635d, 64'he1e40601484768ac, 64'h9579fdbea0e34e26, 64'h2e5b796ed8e11449, 64'hcb465efc128f2318, 64'h930a61ecfd8ec79c, 64'hcad8231c4ec07c64, 64'h076cd21dc2586aaa,
            64'h58dd4893f1055dea, 64'h375fa19347359397, 64'hb950e7b40b4c3ba7, 64'h658b2fcedf5707a0, 64'he07d139bbb9141a6, 64'hab47fd4c47f6ee0f, 64'ha51416c5fb0e88f7, 64'he3ae0cfe2cf15d71);

        // Mode 8: SHAKE-128 (rate=21w, out=32B)
        run_5_system_tests(4'd8, "SHAKE-128", 5'd21, 4, 1'b0, 1'b1,
            64'h5cbf18d82d098158, 64'ha7cbfb93b7dda3f8, 64'h5fd3a626c5d59740, 64'hc82c0f945133b897, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h7d828fe8a42b9c7f, 64'h3e85057650456061, 64'h88bceff693803bd7, 64'h26ef66faac6e1aeb, 64'd0, 64'd0, 64'd0, 64'd0,
            64'hf57c2305a4bbc6d3, 64'h04ab959f717b6c1a, 64'h77817de93368c6c6, 64'hec599661a8449c35, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h8d90c461eb7752f1, 64'h1a07de3c3f85a244, 64'h16be1f46237aede2, 64'h9c057568cf981a2a, 64'd0, 64'd0, 64'd0, 64'd0,
            64'h1a80311eca34420c, 64'h5c66e0d8b8f806e6, 64'h68c201d6212af466, 64'h695dad792ca95818, 64'd0, 64'd0, 64'd0, 64'd0);

        // Mode 9: SHAKE-256 (rate=17w, out=64B)
        run_5_system_tests(4'd9, "SHAKE-256", 5'd17, 8, 1'b0, 1'b1,
            64'h77a8601360663348, 64'h4d11c40c0863681c, 64'heee1f1f83045b48d, 64'h39578be737ea944f, 64'h86536a18ef5ba1d5, 64'haa1f7e52c04457c7, 64'h4f2aa162e426879f, 64'he451e70188bd06eb,
            64'h138da80b2bddb946, 64'h24eb3e74eb3f3b23, 64'h821bb862ea52cd3f, 64'h2f76d56e64270cb5, 64'h00f2c0d8ddc45dd7, 64'hf692b5679d0105cb, 64'h86b49a47491c82fc, 64'hbec4b7b3ac2e2940,
            64'h2846033cbdeb8928, 64'h2fd0bb8905e82b97, 64'h5d2651b9adb1172f, 64'hbda4314781cf4c86, 64'hc4057f4b8c71eed1, 64'hb47febfe2ab7b549, 64'had97db0faa58fd35, 64'h2fa49a1f68c01a76,
            64'heaa8f5b37340ffb7, 64'h76f6a75c70176ebd, 64'ha681f79d8f05311a, 64'h7ad6b963303a7ea4, 64'h48ac3d04bf8d7e75, 64'h9e0b9cd5464e15d2, 64'h91361535a06bc38b, 64'h4aae5dff9e3be8fb,
            64'hd3052b2703cae14e, 64'h827f969ac7e1b1bf, 64'hb18739bbe4c59f3b, 64'h5e7ab0afb59c9eba, 64'h36947a45bd7fa0e3, 64'he566f4e741a86449, 64'hc173f6b71ae222a0, 64'hfaec5a1ddb8ca98b);

        // 2 testcases XOF dài nhiều block & ngắt đồng bộ
        run_long_xof_test(4'd8, "SHAKE-128", 1'b1);
        run_long_xof_test(4'd9, "SHAKE-256", 1'b0);

        $display("\n====================================================");
        if (err_cnt == 0)
            $display("ALL %0d SYSTEM TOP TESTS PASSED (0 ERRORS)!", test_cnt);
        else
            $display("TOP TESTS FAILED: %0d ERROR(S) IN %0d TESTS!", err_cnt, test_cnt);
        $display("====================================================\n");
        $stop;
    end

endmodule
