// Local operator artifact tooling only. Does not read config, serve or enroll.
import {realpathSync} from 'node:fs';
import {dirname,isAbsolute,normalize,parse,sep} from 'node:path';
import {packagePrivateOwnerOperator,verifyPrivateOwnerOperator}
  from './package-private-owner-operator.mjs';

try{
  const [command,path]=process.argv.slice(2);
  if(process.argv.length!==4||!['build','verify'].includes(command)||
     !isAbsolute(path)||normalize(path)!==path||path===parse(path).root||
     path.split(sep).some(segment=>segment==='.vercel'||segment.endsWith('.func'))||
     realpathSync(dirname(path))!==dirname(path))throw Error('arguments');
  if(command==='build')packagePrivateOwnerOperator(path);
  else verifyPrivateOwnerOperator(path);
  process.stdout.write(JSON.stringify({
    artifact:'tradelab.private-owner-tooling.v1',integrity:'verified',
    operation:command,enrollmentPerformed:false,deployable:false,
  })+'\n');
}catch{
  // Do not expose path, environment, stack, or third-party file contents.
  process.stderr.write('Private owner tooling: expected build|verify and a canonical local artifact directory; operation rejected.\n');
  process.exitCode=1;
}
