/******/ (function(modules) { // webpackBootstrap
/******/ 	// The module cache
/******/ 	var installedModules = {};
/******/
/******/ 	// The require function
/******/ 	function __webpack_require__(moduleId) {
/******/
/******/ 		// Check if module is in cache
/******/ 		if(installedModules[moduleId]) {
/******/ 			return installedModules[moduleId].exports;
/******/ 		}
/******/ 		// Create a new module (and put it into the cache)
/******/ 		var module = installedModules[moduleId] = {
/******/ 			i: moduleId,
/******/ 			l: false,
/******/ 			exports: {}
/******/ 		};
/******/
/******/ 		// Execute the module function
/******/ 		modules[moduleId].call(module.exports, module, module.exports, __webpack_require__);
/******/
/******/ 		// Flag the module as loaded
/******/ 		module.l = true;
/******/
/******/ 		// Return the exports of the module
/******/ 		return module.exports;
/******/ 	}
/******/
/******/
/******/ 	// expose the modules object (__webpack_modules__)
/******/ 	__webpack_require__.m = modules;
/******/
/******/ 	// expose the module cache
/******/ 	__webpack_require__.c = installedModules;
/******/
/******/ 	// define getter function for harmony exports
/******/ 	__webpack_require__.d = function(exports, name, getter) {
/******/ 		if(!__webpack_require__.o(exports, name)) {
/******/ 			Object.defineProperty(exports, name, { enumerable: true, get: getter });
/******/ 		}
/******/ 	};
/******/
/******/ 	// define __esModule on exports
/******/ 	__webpack_require__.r = function(exports) {
/******/ 		if(typeof Symbol !== 'undefined' && Symbol.toStringTag) {
/******/ 			Object.defineProperty(exports, Symbol.toStringTag, { value: 'Module' });
/******/ 		}
/******/ 		Object.defineProperty(exports, '__esModule', { value: true });
/******/ 	};
/******/
/******/ 	// create a fake namespace object
/******/ 	// mode & 1: value is a module id, require it
/******/ 	// mode & 2: merge all properties of value into the ns
/******/ 	// mode & 4: return value when already ns object
/******/ 	// mode & 8|1: behave like require
/******/ 	__webpack_require__.t = function(value, mode) {
/******/ 		if(mode & 1) value = __webpack_require__(value);
/******/ 		if(mode & 8) return value;
/******/ 		if((mode & 4) && typeof value === 'object' && value && value.__esModule) return value;
/******/ 		var ns = Object.create(null);
/******/ 		__webpack_require__.r(ns);
/******/ 		Object.defineProperty(ns, 'default', { enumerable: true, value: value });
/******/ 		if(mode & 2 && typeof value != 'string') for(var key in value) __webpack_require__.d(ns, key, function(key) { return value[key]; }.bind(null, key));
/******/ 		return ns;
/******/ 	};
/******/
/******/ 	// getDefaultExport function for compatibility with non-harmony modules
/******/ 	__webpack_require__.n = function(module) {
/******/ 		var getter = module && module.__esModule ?
/******/ 			function getDefault() { return module['default']; } :
/******/ 			function getModuleExports() { return module; };
/******/ 		__webpack_require__.d(getter, 'a', getter);
/******/ 		return getter;
/******/ 	};
/******/
/******/ 	// Object.prototype.hasOwnProperty.call
/******/ 	__webpack_require__.o = function(object, property) { return Object.prototype.hasOwnProperty.call(object, property); };
/******/
/******/ 	// __webpack_public_path__
/******/ 	__webpack_require__.p = "/packs/";
/******/
/******/
/******/ 	// Load entry module and return exports
/******/ 	return __webpack_require__(__webpack_require__.s = "./app/javascript/packs/application.js");
/******/ })
/************************************************************************/
/******/ ({

/***/ "./app/javascript/packs/application.js":
/*!*********************************************!*\
  !*** ./app/javascript/packs/application.js ***!
  \*********************************************/
/*! no static exports found */
/***/ (function(module, exports) {

throw new Error("Module build failed (from ./node_modules/babel-loader/lib/index.js):\nSyntaxError: /home/app/webapp/app/javascript/packs/application.js: Unexpected keyword 'function'. (154:19)\n\n  152 |         setting.columns.forEach((c) => initialColumnSearchValues.push(c.search.search));\n  153 |       },\n> 154 |       setInterval( function () {\n      |                    ^\n  155 |         table.ajax.reload();\n  156 |       }, 30000 );\n  157 |\n    at Parser._raise (/home/app/webapp/node_modules/@babel/parser/lib/index.js:816:17)\n    at Parser.raiseWithData (/home/app/webapp/node_modules/@babel/parser/lib/index.js:809:17)\n    at Parser.raise (/home/app/webapp/node_modules/@babel/parser/lib/index.js:770:17)\n    at Parser.checkReservedWord (/home/app/webapp/node_modules/@babel/parser/lib/index.js:12151:12)\n    at Parser.parseIdentifierName (/home/app/webapp/node_modules/@babel/parser/lib/index.js:12112:12)\n    at Parser.parseIdentifier (/home/app/webapp/node_modules/@babel/parser/lib/index.js:12084:23)\n    at Parser.parseBindingAtom (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10333:17)\n    at Parser.parseMaybeDefault (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10395:50)\n    at Parser.parseAssignableListItem (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10375:23)\n    at Parser.parseBindingList (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10367:24)\n    at Parser.parseFunctionParams (/home/app/webapp/node_modules/@babel/parser/lib/index.js:13276:24)\n    at Parser.parseMethod (/home/app/webapp/node_modules/@babel/parser/lib/index.js:11922:10)\n    at Parser.parseObjectMethod (/home/app/webapp/node_modules/@babel/parser/lib/index.js:11851:19)\n    at Parser.parseObjPropValue (/home/app/webapp/node_modules/@babel/parser/lib/index.js:11884:23)\n    at Parser.parsePropertyDefinition (/home/app/webapp/node_modules/@babel/parser/lib/index.js:11808:10)\n    at Parser.parseObjectLike (/home/app/webapp/node_modules/@babel/parser/lib/index.js:11699:25)\n    at Parser.parseExprAtom (/home/app/webapp/node_modules/@babel/parser/lib/index.js:11223:23)\n    at Parser.parseExprSubscripts (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10881:23)\n    at Parser.parseUpdate (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10861:21)\n    at Parser.parseMaybeUnary (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10839:23)\n    at Parser.parseExprOps (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10696:23)\n    at Parser.parseMaybeConditional (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10670:23)\n    at Parser.parseMaybeAssign (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10633:21)\n    at /home/app/webapp/node_modules/@babel/parser/lib/index.js:10595:39\n    at Parser.allowInAnd (/home/app/webapp/node_modules/@babel/parser/lib/index.js:12334:12)\n    at Parser.parseMaybeAssignAllowIn (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10595:17)\n    at Parser.parseExprListItem (/home/app/webapp/node_modules/@babel/parser/lib/index.js:12076:18)\n    at Parser.parseCallExpressionArguments (/home/app/webapp/node_modules/@babel/parser/lib/index.js:11085:22)\n    at Parser.parseCoverCallAndAsyncArrowHead (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10992:29)\n    at Parser.parseSubscript (/home/app/webapp/node_modules/@babel/parser/lib/index.js:10925:19)");

/***/ })

/******/ });
//# sourceMappingURL=application-05a0d21e7299ca70b787.js.map