import {test} from 'node:test';
import assert from 'node:assert/strict';
import {pageSchema} from '../service/schema.js';
test('饮食计划兼容旧文字，支持餐次与估算来源，拒绝空餐和重复编号',()=>{
 const page={title:'饮食',category:'nutrition_plan',body:'旧文字保留',linkedRecordIDs:[],active:false};
 assert.ok(pageSchema.safeParse(page).success);
 const meal={id:'breakfast',title:'早餐',notes:'',foods:[{id:'food',name:'鸡蛋',quantity:'1个',proteinG:{value:6,source:'agent_estimate',basis:'按一个中等鸡蛋估算'}}]};
 const result=pageSchema.parse({...page,nutritionPlan:{meals:[meal]}});
 assert.equal(result.body,page.body);assert.equal(result.nutritionPlan!.meals[0]!.foods[0]!.caloriesKcal,undefined);
 for(const meals of [[],[meal,meal],[{...meal,foods:[]}],[{...meal,foods:[{...meal.foods[0],proteinG:{value:-1,source:'user'}}]}]])assert.equal(pageSchema.safeParse({...page,nutritionPlan:{meals}}).success,false);
});
