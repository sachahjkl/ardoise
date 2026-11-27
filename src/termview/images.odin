package termview

// The images of a screen (the kitty graphics protocol): the source lists the placements of each picture (where, how
// large, which part, which layer), and the pixels of an image new to the view; the view keeps a texture per image
// and generation, made once, and draws the placements under the text or over it. A frame reads no pixels of an image
// it already has.

import "core:slice"
import "gt:draw"
import "gt:render"

Image_Layer :: enum u8 { Below_Background, Below_Text, Above_Text }

// A placement of an image, in pixels from the grid's top left (of the rows shown).
Image_Place :: struct {
	key:    u64,        // the image's id and generation: its texture
	layer:  Image_Layer,
	z:      i32,
	dst:    draw.Rect,
	src:    draw.Rect,  // in the image's pixels
}

// An image's pixels the view has no texture for yet (RGBA, owned by the view until it is uploaded).
Image_Pixels :: struct {
	key:           u64,
	width, height: int,
	rgba:          []u8,
}

@(private)
Image_Tex :: struct { tex: render.Texture, w, h: int, used: u64 }

// (in the draw, which has the renderer) The pixels waiting are uploaded; the textures no placement used go.
@(private)
images_upload :: proc(v: ^View, dc: ^draw.Context) {
	if v.textures == nil { v.textures = make(map[u64]Image_Tex, allocator = v.lines.allocator) }
	for p in v.pixels {
		if _, has := v.textures[p.key]; !has {
			t := render.create_texture_rgba(dc.renderer, p.width, p.height, mips = false)
			if t != 0 {
				render.update_texture_rgba(dc.renderer, t, 0, 0, p.width, p.height, p.rgba)
				v.textures[p.key] = {t, p.width, p.height, v.draws}
			}
		}
		delete(p.rgba, v.lines.allocator)
	}
	clear(&v.pixels)
}

// The placements of one layer, in their z order.
@(private)
images_draw :: proc(v: ^View, dc: ^draw.Context, origin: [2]f32, layers: bit_set[Image_Layer]) {
	if len(v.places) == 0 { return }
	slice.sort_by(v.places[:], proc(a, b: Image_Place) -> bool { return a.layer < b.layer || a.layer == b.layer && a.z < b.z })
	for p in v.places {
		if p.layer not_in layers { continue }
		t, has := &v.textures[p.key]
		if !has { continue }
		t.used = v.draws
		dst := draw.Rect{origin + p.dst.min, origin + p.dst.max}
		draw.image(dc, t.tex, dst, p.src)
	}
}

@(private)
images_forget :: proc(v: ^View, dc: ^draw.Context) {
	gone := make([dynamic]u64, 0, 4, context.temp_allocator)
	for k, t in v.textures { if t.used + 120 < v.draws { append(&gone, k) } }   // (two seconds unseen at 60 Hz)
	for k in gone {
		render.destroy_texture(dc.renderer, v.textures[k].tex)
		delete_key(&v.textures, k)
	}
}

// (the view's end)
@(private)
images_destroy :: proc(v: ^View) {
	for p in v.pixels { delete(p.rgba, v.lines.allocator) }
	delete(v.pixels)
	delete(v.places)
	delete(v.textures)
}

// Whether the view has a texture for an image (the source then reads no pixels of it).
has_image :: proc(v: ^View, key: u64) -> bool {
	if _, kept := v.textures[key]; kept { return true }
	for p in v.pixels { if p.key == key { return true } }
	return false
}
