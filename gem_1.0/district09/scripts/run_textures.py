import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import d09_textures as T
t=time.time()
force = '--force' in sys.argv
T.build_all(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'textures'), force=force)
print('textures done in %.1fs' % (time.time()-t))
