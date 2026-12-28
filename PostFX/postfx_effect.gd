@tool
class_name PostFXEffect
extends CompositorEffect
## Base class of the full-screen post-process experiments: a compute shader run once per
## frame over the rendered image, after the transparent pass.
##
## A subclass gives the shader's path (_get_shader_path) and up to 16 float parameters
## (_get_params), and sets needs_normal_roughness / needs_color_copy in its _init if it
## reads those. Its shader includes res://PostFX/postfx_inc.glslinc, which declares the
## bindings this class fills:
##   0  color          the frame, rgba16f, read and written in place
##   1  depth_tex      the depth buffer (reverse Z: 1 near, 0 far / sky)
##   2  normal_tex     view-space normal + roughness (Forward+), or depth if not asked for
##   3  scene          the renderer's scene data (projection matrices)
##   4  color_copy     a copy of the frame taken before the shader runs, or depth if not
##                     asked for - for shaders that read neighbours while writing the frame
## and a push constant: the raster size, the view index, the frame counter (`reserved`) and
## the parameters. A subclass may add buffers or textures at bindings 5 and up
## (_get_extra_uniforms) and run passes of its own before the main one (_before_render).
##
## POST_TRANSPARENT is the last callback Godot offers, and it runs before glow and
## tonemapping: the colour read here is linear HDR, and glow is added on top afterwards.
## Attach to a Compositor, on a WorldEnvironment or a Camera3D.

const MAX_PARAMS := 16
const GROUP_SIZE := 8

## Set in a subclass's _init when its shader reads binding 4.
var needs_color_copy := false
## Set in memory by the menu's effect stack (Menu/effect_stack.gd) where an effect before this
## one in the stack has tonemapped the frame: one that tonemaps itself then takes the colours
## as they come.
var input_is_display := false

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _copy_shader: RID
var _copy_pipeline: RID
var _sampler: RID
var _failed := false
## Counts render callbacks; the shader reads it as pc.reserved (exact up to 2^24).
var _frame := 0
## The raster size of the callback being run, for _get_params and _before_render.
var _raster_size := Vector2i.ZERO
## The main pass's push constant for view 0, for a _before_render pass that reads the same
## parameters (raster size, frame counter and _get_params, as postfx_inc.glslinc lays them out).
var _push := PackedFloat32Array()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT


## The compute shader, a .glsl file imported as RDShaderFile.
func _get_shader_path() -> String:
	return ""


## The shader's parameters, at most MAX_PARAMS floats, in the order the shader reads them.
func _get_params() -> PackedFloat32Array:
	return PackedFloat32Array()


## Whether the effect does the scene's tonemapping itself, so that the environment has to be
## Linear with exposure 1 and no glow. One that does also has set_scene_tonemap().
func tonemaps_itself() -> bool:
	return false


## Tells an effect that tonemaps itself the exposure and white of the scene it is put on.
func set_scene_tonemap(_exposure: float, _white: float) -> void:
	pass


## Called once per frame before the main pass, on the render thread, for a subclass that
## runs compute passes of its own. `uniforms` are bindings 0 to 4 of the first view, as the
## main pass gets them; add the shader's own after them. `_rd`, `_sampler`, `_load_shader`,
## `_uniform` and `_push` are for its use.
func _before_render(_size: Vector2i, _uniforms: Array[RDUniform], _frame_number: int) -> void:
	pass


## Extra uniforms of the main pass, at bindings 5 and up, for the view being drawn.
func _get_extra_uniforms(_view: int) -> Array[RDUniform]:
	return []


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		# Freeing the shader frees the pipeline made from it.
		for rid in [_shader, _copy_shader]:
			if rid.is_valid():
				_rd.free_rid(rid)
		if _sampler.is_valid():
			_rd.free_rid(_sampler)


## Builds the pipeline on first use, on the render thread, where _render_callback runs.
func _ensure_pipeline() -> bool:
	if _pipeline.is_valid():
		return true
	if _failed:
		return false
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		_failed = true
		return false
	_shader = _load_shader(_get_shader_path())
	if needs_color_copy:
		_copy_shader = _load_shader("res://PostFX/copy.glsl")
	if not _shader.is_valid() or (needs_color_copy and not _copy_shader.is_valid()):
		_failed = true
		return false
	_pipeline = _rd.compute_pipeline_create(_shader)
	if needs_color_copy:
		_copy_pipeline = _rd.compute_pipeline_create(_copy_shader)
	var state := RDSamplerState.new()
	state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler = _rd.sampler_create(state)
	return _pipeline.is_valid()


func _load_shader(path: String) -> RID:
	var file := load(path) as RDShaderFile
	if file == null:
		push_error("PostFXEffect: cannot load shader %s" % path)
		return RID()
	var spirv := file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("PostFXEffect: %s: %s" % [path, spirv.compile_error_compute])
		return RID()
	return _rd.shader_create_from_spirv(spirv)


func _render_callback(_callback_type: int, render_data: RenderData) -> void:
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene_data := render_data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or scene_data == null or not _ensure_pipeline():
		return
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return

	_raster_size = size
	var params := _get_params()
	if params.size() > MAX_PARAMS:
		push_error("PostFXEffect: more than %d parameters" % MAX_PARAMS)
		params.resize(MAX_PARAMS)
	_frame = (_frame + 1) & 0xffffff
	var push := PackedFloat32Array([size.x, size.y, 0.0, _frame])
	push.append_array(params)
	push.resize(4 + MAX_PARAMS)
	_push = push

	var has_normals := needs_normal_roughness and buffers.has_texture(&"forward_clustered", &"normal_roughness")
	if needs_color_copy:
		_ensure_color_copy(buffers, size)

	var groups := Vector2i((size.x - 1) / GROUP_SIZE + 1, (size.y - 1) / GROUP_SIZE + 1)
	for view in buffers.get_view_count():
		var color := buffers.get_color_layer(view)
		var depth := buffers.get_depth_layer(view)
		var normal := depth
		if has_normals:
			normal = buffers.get_texture_slice(&"forward_clustered", &"normal_roughness", view, 0, 1, 1)
		var copy := depth
		if needs_color_copy:
			copy = buffers.get_texture_slice(&"postfx", &"color_copy", view, 0, 1, 1)
			var copy_set := UniformSetCacheRD.get_cache(_copy_shader, 0, [
				_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 0, [color]),
				_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, [copy]),
			] as Array[RDUniform])
			var copy_list := _rd.compute_list_begin()
			_rd.compute_list_bind_compute_pipeline(copy_list, _copy_pipeline)
			_rd.compute_list_bind_uniform_set(copy_list, copy_set, 0)
			_rd.compute_list_dispatch(copy_list, groups.x, groups.y, 1)
			_rd.compute_list_end()

		var uniforms: Array[RDUniform] = [
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 0, [color]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, [_sampler, depth]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, [_sampler, normal]),
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 3, [scene_data.get_uniform_buffer()]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 4, [_sampler, copy]),
		]
		if view == 0:
			_before_render(size, uniforms, _frame)
		uniforms.append_array(_get_extra_uniforms(view))
		var uniform_set := UniformSetCacheRD.get_cache(_shader, 0, uniforms)
		push[2] = view
		var bytes := push.to_byte_array()
		var list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(list, _pipeline)
		_rd.compute_list_bind_uniform_set(list, uniform_set, 0)
		_rd.compute_list_set_push_constant(list, bytes, bytes.size())
		_rd.compute_list_dispatch(list, groups.x, groups.y, 1)
		_rd.compute_list_end()


## The copy lives with the render buffers, so it is resized and freed with them.
func _ensure_color_copy(buffers: RenderSceneBuffersRD, size: Vector2i) -> void:
	if buffers.has_texture(&"postfx", &"color_copy"):
		var existing := buffers.get_texture_format(&"postfx", &"color_copy")
		if existing.width == size.x and existing.height == size.y:
			return
		buffers.clear_context(&"postfx")
	# rgba16f, as the colour buffer and copy.glsl's image format are.
	buffers.create_texture(&"postfx", &"color_copy", RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT,
			RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT,
			RenderingDevice.TEXTURE_SAMPLES_1, size, buffers.get_view_count(), 1, true, false)


func _uniform(type: int, binding: int, ids: Array) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u


## A storage buffer of `bytes` bytes, cleared to zero. RenderingDevice leaves a buffer made
## without data uninitialised, holding whatever a freed buffer left in that memory - such as
## the last scene's effect's - and a pass that reads one before writing it (a search over
## garbage bucket bounds) can hang the GPU until the driver removes the device.
func _zeroed_storage_buffer(bytes: int) -> RID:
	var rid := _rd.storage_buffer_create(bytes)
	_rd.buffer_clear(rid, 0, bytes)
	return rid
