#if defined(PHYSICS_BOX3D_EXTENSION)
extern "C" void ScriptB3DExt();
#endif

extern "C" void physics_box3d()
{
#if defined(PHYSICS_BOX3D_EXTENSION)
    ScriptB3DExt();
#endif
}
