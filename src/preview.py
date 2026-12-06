# render what the NES will show (exact integer sim -> dithered 4 grey levels), next to the teacher
import numpy as np, sys; from PIL import Image
sim=np.load('sim.npy'); Q=np.load('Q.npy'); T=np.load('teacher.npy')
grey=np.array([0,0x66,0xAD,0xFF])
rows=[]
for k,t in enumerate((0,16,40)):
    s=sim[k]; lv=np.zeros_like(s)
    for y in range(60):
        for x in range(64): lv[y,x]=Q[(y&1)*2+(x&1)][s[y,x]]
    rows.append(np.concatenate([(T[t]*255).astype(int), grey[lv]],1))
img=np.concatenate(rows,0).astype('uint8')
Image.fromarray(img).resize((img.shape[1]*4,img.shape[0]*4),0).save(sys.argv[1])
