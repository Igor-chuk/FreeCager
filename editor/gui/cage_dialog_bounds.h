#pragma once
#include "editor/themes/editor_scale.h"
#include "scene/main/window.h"
#include "servers/display/display_server.h"

// Studio tools work even when the editor's enforced minimum viewport exceeds the actual display.
// Coordinates are physical monitor pixels for a native popup; embedded popups use the embedder's local units.
namespace CageDialogBounds {
inline Rect2i safe_area(Window *w) {
 DisplayServer *ds=DisplayServer::get_singleton();if(!ds||!w){return Rect2i();}
 const Window *parent=w->get_parent_visible_window();
 const int screen=ds->window_get_current_screen(parent?parent->get_window_id():DisplayServerEnums::MAIN_WINDOW_ID);
 Rect2i area=ds->screen_get_usable_rect(screen);
 Viewport *embed=w->get_embedder();
 if(embed){
  const Transform2D t=embed->get_screen_transform_internal(true);
  if(!Math::is_zero_approx(t.determinant())){area=Rect2i(t.affine_inverse().xform(Rect2(area)).intersection(embed->get_visible_rect()));}
 }
 return area.grow_individual(-8,-MAX(28,int(26*EDSCALE)),-8,-8);
}
inline void show(Window *w,Size2i preferred) {
 const Rect2i area=safe_area(w);
 if(area.size.x<80||area.size.y<80){if(!w->is_visible()){w->popup_centered_clamped(preferred);}return;}
 const Size2i fit=preferred.min(area.size);
 if(w->is_visible()){
  w->set_size(fit);w->set_position(area.position+(area.size-w->get_size()).max(Size2i())/2);
 } else {w->popup(Rect2i(area.position+(area.size-fit)/2,fit));}
}
}
