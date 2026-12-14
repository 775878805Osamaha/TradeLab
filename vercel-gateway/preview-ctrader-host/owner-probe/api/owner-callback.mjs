import {runtimeOwnerCheck} from '../owner-check.mjs';
export default (req,res)=>runtimeOwnerCheck(req,res,'callback');
