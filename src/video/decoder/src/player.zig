//! Minimal SDL2-backed video window.
//!
//! Playback is just: decode a frame -> hand its YUV planes to the GPU -> show
//! it -> wait until the next frame is due -> repeat. We use an SDL "IYUV"
//! (planar 4:2:0) texture so the GPU does the YUV->RGB conversion for us; we
//! only have to copy the three planes across.
//!
//! Our decoded planes are padded to whole macroblocks (multiples of 16), so the
//! plane stride is wider than the visible image. SDL lets us pass each plane's
//! own pitch, so we hand it the padded strides and size the texture to the
//! cropped (real) dimensions — it samples only the visible region.

const std = @import("std");
const Frame = @import("decoder.zig").Frame;

const c = @cImport({
    @cInclude("SDL2/SDL.h");
});

pub const Player = struct {
    window: *c.SDL_Window,
    renderer: *c.SDL_Renderer,
    texture: *c.SDL_Texture,
    width: u32,
    height: u32,

    pub fn init(width: u32, height: u32, scale: u32) !Player {
        if (c.SDL_Init(c.SDL_INIT_VIDEO) != 0) {
            std.debug.print("SDL_Init failed: {s}\n", .{c.SDL_GetError()});
            return error.SdlInit;
        }
        errdefer c.SDL_Quit();

        // Desired window size is the video scaled up, but never larger than the
        // display's usable area (minus a little margin for the title bar / panel),
        // so a full-size video can't open bigger than the screen.
        var win_w = width * scale;
        var win_h = height * scale;
        var bounds: c.SDL_Rect = undefined;
        if (c.SDL_GetDisplayUsableBounds(0, &bounds) == 0) {
            const max_w: u32 = @intCast(@max(bounds.w - 80, 320));
            const max_h: u32 = @intCast(@max(bounds.h - 120, 240));
            if (win_w > max_w or win_h > max_h) {
                // Shrink to fit while preserving aspect ratio.
                const sw = @as(f64, @floatFromInt(max_w)) / @as(f64, @floatFromInt(win_w));
                const sh = @as(f64, @floatFromInt(max_h)) / @as(f64, @floatFromInt(win_h));
                const f = @min(sw, sh);
                win_w = @intFromFloat(@as(f64, @floatFromInt(win_w)) * f);
                win_h = @intFromFloat(@as(f64, @floatFromInt(win_h)) * f);
            }
        }

        const win = c.SDL_CreateWindow(
            "MPEG-1 player",
            c.SDL_WINDOWPOS_CENTERED,
            c.SDL_WINDOWPOS_CENTERED,
            @intCast(win_w),
            @intCast(win_h),
            c.SDL_WINDOW_SHOWN | c.SDL_WINDOW_RESIZABLE,
        ) orelse {
            std.debug.print("SDL_CreateWindow failed: {s}\n", .{c.SDL_GetError()});
            return error.SdlWindow;
        };
        errdefer c.SDL_DestroyWindow(win);

        const ren = c.SDL_CreateRenderer(win, -1, c.SDL_RENDERER_ACCELERATED | c.SDL_RENDERER_PRESENTVSYNC) orelse {
            std.debug.print("SDL_CreateRenderer failed: {s}\n", .{c.SDL_GetError()});
            return error.SdlRenderer;
        };
        errdefer c.SDL_DestroyRenderer(ren);

        // Map the video onto the window, letterboxing to preserve aspect ratio
        // when the window is resized or clamped to the screen.
        _ = c.SDL_RenderSetLogicalSize(ren, @intCast(width), @intCast(height));
        _ = c.SDL_RenderSetIntegerScale(ren, c.SDL_FALSE);

        const tex = c.SDL_CreateTexture(
            ren,
            c.SDL_PIXELFORMAT_IYUV, // planar Y, then U(=Cb), then V(=Cr)
            c.SDL_TEXTUREACCESS_STREAMING,
            @intCast(width),
            @intCast(height),
        ) orelse {
            std.debug.print("SDL_CreateTexture failed: {s}\n", .{c.SDL_GetError()});
            return error.SdlTexture;
        };

        return .{ .window = win, .renderer = ren, .texture = tex, .width = width, .height = height };
    }

    pub fn deinit(self: *Player) void {
        c.SDL_DestroyTexture(self.texture);
        c.SDL_DestroyRenderer(self.renderer);
        c.SDL_DestroyWindow(self.window);
        c.SDL_Quit();
    }

    /// Upload one decoded frame and present it. The frame's planes may be padded
    /// to macroblock boundaries; we pass their real strides as the pitch.
    pub fn present(self: *Player, frame: *const Frame) void {
        _ = c.SDL_UpdateYUVTexture(
            self.texture,
            null,
            frame.y.ptr,
            @intCast(frame.lumaStride()),
            frame.cb.ptr,
            @intCast(frame.chromaStride()),
            frame.cr.ptr,
            @intCast(frame.chromaStride()),
        );
        _ = c.SDL_RenderClear(self.renderer);
        _ = c.SDL_RenderCopy(self.renderer, self.texture, null, null);
        c.SDL_RenderPresent(self.renderer);
    }

    /// Drain pending events; returns true if the user asked to quit
    /// (window close or Esc/q).
    pub fn shouldQuit(self: *Player) bool {
        _ = self;
        var ev: c.SDL_Event = undefined;
        while (c.SDL_PollEvent(&ev) != 0) {
            if (ev.type == c.SDL_QUIT) return true;
            if (ev.type == c.SDL_KEYDOWN) {
                const k = ev.key.keysym.sym;
                if (k == c.SDLK_ESCAPE or k == c.SDLK_q) return true;
            }
        }
        return false;
    }

    /// Sleep roughly `ms` milliseconds (frame pacing).
    pub fn delay(self: *Player, ms: u32) void {
        _ = self;
        c.SDL_Delay(ms);
    }

    /// Keep the window open until the user closes it (used after the last frame).
    pub fn waitUntilClosed(self: *Player) void {
        while (!self.shouldQuit()) {
            c.SDL_Delay(16);
        }
    }
};
