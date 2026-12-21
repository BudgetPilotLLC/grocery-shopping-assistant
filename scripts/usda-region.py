import os,sys,re,json,datetime as dt,io
from pathlib import Path
sys.path.insert(0,str(Path.home()/'.pantrycents/pdf-reader'))
import pypdf
source='https://www.ams.usda.gov/mnreports/fvwretail.pdf'
def parse(data):
 if not data.startswith(b'%PDF-') or len(data)>12000000:raise ValueError('Invalid USDA document')
 doc=pypdf.PdfReader(io.BytesIO(data))
 if len(doc.pages)>80:raise ValueError('Unexpected report size')
 if 'Weekly Grocery Store Specialty Crops Feature Activity' not in doc.pages[0].extract_text(extraction_mode='layout'):raise ValueError('Wrong report')
 conventional=False
 rows={}
 for page in doc.pages:
  text=page.extract_text(extraction_mode='layout')
  if 'REGIONAL CONVENTIONAL DETAILS' in text:conventional=True
  if 'REGIONAL ORGANIC DETAILS' in text:break
  if not re.search(r'NORTHEAST U.S.\s+SOUTHEAST U.S.\s+MIDWEST U.S.',text):continue
  if not conventional or not any(106<=l.find('SOUTHEAST U.S.')<=110 for l in text.splitlines()) or not any('Wtd' in l[121:132] and 'Number' in l[110:124] for l in text.splitlines()):raise ValueError('Unexpected header')
  stamp=re.search(r'(\w+,\s+\w+\s+\d+,\s+\d{4}) - Page (\d+)',text)
  date=dt.datetime.strptime(stamp[1],'%A, %B %d, %Y').date()
  lines=text.splitlines()
  for i,line in enumerate(lines[:-1]):
   if len(line)<125 or not re.match('[A-Z]',line) or line[17:19].strip() or line[36:38].strip() or line[56:59].strip():continue
   if lines[i+1].strip() and (lines[i+1].startswith(' ') or len(lines[i+1].strip())<16):continue
   name,variety,unit=[v.strip() for v in [line[:18],line[18:38],line[38:58]]]
   if not re.fullmatch(r'each|per (?:lb|bunch)|\d+(?:\.\d+)? (?:lb|oz|ct)(?: bag| bags| package| container)?',unit):continue
   if not re.fullmatch(r"[A-Za-z -]+",name) or not re.fullmatch(r"[A-Za-z -]*",variety):continue
   match=re.fullmatch(r'\s*(\d+\.\d\d)(?: - (\d+\.\d\d))?\s+(\d+)\s+(\d+\.\d\d)\s*',line[99:131])
   if not match:continue
   lo,hi,n,price=match.groups()
   if not (0<float(lo)<=float(price)<=float(hi or lo)<=100 and int(n)>=10):continue
   label=' '.join([name,variety]).strip()+' · '+unit
   rows[label]=dict(label=label,ads=int(n),cents=round(float(price)*100),reported=date.isoformat(),page=int(stamp[2]))
 else:raise ValueError('Missing section boundary')
 if len({r['reported'] for r in rows.values()})!=1 or len(rows)<5:raise ValueError('Layout changed')
 return list(rows.values())
if __name__=='__main__':
 records=parse(Path(sys.argv[1]).read_bytes())
 print(json.dumps(records))
