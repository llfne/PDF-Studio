from reportlab.pdfgen import canvas
from reportlab.lib.colors import HexColor
from reportlab.lib.pagesizes import A4
from math import sin
c=canvas.Canvas('Resources/山海手记.pdf',pagesize=A4)
c.setTitle('Coastal Studies')
w,h=A4
for i,(title,sub,palette) in enumerate([
    ('Stillwater','The lake at first light',['f8f4ea','fe905c','adcfc9','77afb7','497f9c','20567d','18355b']),
    ('Headlands','On the northern shore',['faf4e6','f0af3e','e0c6a1','db9272','b86251','934447','502f41']),
    ('Pine Ridge','A path through the mist',['f2f6e9','f4b245','bed9bc','87b6a8','4b8e82','215e64','103941'])]):
    colors=[HexColor('#'+x) for x in palette]
    def ink(n): c.setFillColor(colors[n]);c.setStrokeColor(colors[n])
    def write(x,y,t,font='Helvetica',size=11):
        c.setFont(font,size);c.drawString(x,y,t)
    ink(0);c.rect(0,0,w,h,fill=1,stroke=0)
    ink(-1);write(46,777,'C O A S T A L    S T U D I E S','Helvetica-Bold',12)
    write(468,777,'VOL.   0'+str(i+1),'Courier',13)
    c.setLineWidth(.6);c.line(46,755,w-46,755)
    write(44,634,title,'Times-Roman',94)
    write(49,593,sub,'Times-Italic',23)
    ink(1);c.circle(407-100*i,451,71,fill=1,stroke=0)
    for j in range(5):
        ink(j+2)
        def ridge(x):
            return 403-63*j+47*sin(x*.008+j*4+i)+13*sin(x*.028+i+j)+3*sin(x*.071+3*j)+1.5*sin(.2*x+j)
        p=c.beginPath();p.moveTo(-1,0)
        for x in range(-1,603,2):p.lineTo(x,ridge(x))
        p.lineTo(603,0);p.close();c.drawPath(p,fill=1,stroke=0)
        c.setLineWidth(.4);c.setStrokeColor(colors[0]);c.setStrokeAlpha(.4)
        for k in range(1,10):
            p=c.beginPath();p.moveTo(-1,ridge(-1)-k*6)
            for x in range(0,602,3):p.lineTo(x,ridge(x)-k*(6+2*sin(.018*x)))
            c.drawPath(p,stroke=1)
        c.setStrokeAlpha(1)
    ink(0);write(46,40,'F I E L D   N O T E S     /     P D F   S T U D I O','Helvetica-Bold',10)
    write(505,40,'0'+str(i+1),'Courier',16)
    c.showPage()
c.save()
